# SPDX-License-Identifier: GPL-3.0-or-later
"""Module for saving and loading projects."""
import json
import logging
import re
from gettext import gettext as _
from operator import itemgetter

from gi.repository import Gio, Graphs

import gio_pyio

from graphs import migrate, utilities

CURRENT_PROJECT_VERSION = 2


class ProjectParseError(Exception):
    """Custom error for parsing projects."""

    def __init__(self, message: str, log: bool = True):
        super().__init__()
        self.message = message
        self.log = log


PROJECT_KEYS = [
    "version",
    "data",
    "figure-settings",
    "history-states",
    "history-position",
    "view-history-states",
    "view-history-position",
]


class ProjectMigrator:
    """
    Migrate project data to be compatible with the current version of Graphs.

    Migration is based on version to version basis, so migrating from v1 to v3
    would involve migrating from v1 to v2 first and then migrating from v2
    to v3.
    """

    beta_pattern = re.compile(r"^\d+\.\d+\.\d+-[0-9a-f]{8}$")

    def __init__(
        self,
        project_dict: dict,
        parse_flags: Graphs.ProjectParseFlags,
    ):
        # Verify all keys are present
        try:
            for key in PROJECT_KEYS:
                project_dict[key]
        except KeyError as e:
            raise ProjectParseError(_("Project file is missing data")) from e

        self._project_dict = project_dict
        self.parse_flags = parse_flags

        # check beta version
        beta_version = bool(self.beta_pattern.match(project_dict["version"]))
        check_beta = not parse_flags & Graphs.ProjectParseFlags.ALLOW_BETA
        if beta_version and check_beta:
            raise ProjectParseError("BETA_DISALLOWED", False)

    def migrate(self) -> dict:
        """Perform needed migrations."""
        try:
            project_version = int(self._project_dict["project-version"])
            assert project_version > 0
        except KeyError:
            project_version = 1

        if project_version > CURRENT_PROJECT_VERSION:
            raise ProjectParseError(
                _("Project is from a newer incompatible version of Graphs"),
            )

        if CURRENT_PROJECT_VERSION == project_version:
            return self._project_dict

        # Migrate a project one version at a time
        current_version = project_version
        while current_version < CURRENT_PROJECT_VERSION:
            current_version += 1
            getattr(self, f"_migrate_v{current_version}")()
        return self._project_dict

    def _migrate_v2(self):
        logging.debug("migrating project v1 to v2")
        # Figure settings entries are now properly stored in hyphon-case
        self._project_dict["figure-settings"] = {
            key.replace("_", "-"): value
            for (key, value) in self._project_dict["figure-settings"].items()
        }

        self._migrate_inserted_scale(2)  # log2 scale added

        # Handle items no longer making use of uuid as well as xdata and ydata
        # being stored in a tuple as data. Also truncate the Graphs prefix
        # before the typename
        def _item_dict(item):
            return_item = {
                key: value
                for (key, value) in item.items()
                if key not in ("uuid", "xdata", "ydata")
            }
            return_item["data"] = (item["xdata"], item["ydata"], None, None)
            return_item["type"] = return_item["type"][6:]
            return return_item

        item_positions = []
        data = []
        for item in self._project_dict["data"]:
            item_positions.append(item["uuid"])
            data.append(_item_dict(item))
        self._project_dict["data"] = data
        history_states = self._project_dict["history-states"]
        n_states = len(history_states)
        history_pos = self._project_dict["history-position"]
        while history_pos < 1:
            for (change_type, change) in history_states[history_pos][0]:
                match change_type:
                    case Graphs.ChangeType.ITEM_ADDED:
                        item_positions.append(change["uuid"])
                    case Graphs.ChangeType.ITEM_REMOVED:
                        item_positions.remove(change[1]["uuid"])
                    case Graphs.ChangeType.ITEMS_SWAPPED:
                        uuid = item_positions.pop(change[0])
                        item_positions.insert(change[1], uuid)
            history_pos += 1
        data_changes = {}
        for state_index, state in enumerate(reversed(history_states)):
            state_index = n_states - state_index - 1
            new_state = []
            for change_type, change in reversed(state[0]):
                match change_type:
                    case Graphs.ChangeType.ITEM_ADDED:
                        item_positions.remove(change["uuid"])
                        change = _item_dict(change)
                    case Graphs.ChangeType.ITEM_REMOVED:
                        item_positions.insert(change[0], change[1]["uuid"])
                        change = [change[0], _item_dict(change[1])]
                    case Graphs.ChangeType.ITEMS_SWAPPED:
                        uuid = item_positions.pop(change[1])
                        item_positions.insert(change[0], uuid)
                    case Graphs.ChangeType.ITEM_PROPERTY_CHANGED:
                        change[0] = item_positions.index(change[0])
                        if change[1] in ("xdata", "ydata"):
                            # Consolidate two change entries into a single one
                            try:
                                data_change = data_changes[state_index]
                                if change[1] == "xdata":
                                    data_change[0] = change[2:]
                                else:
                                    data_change[1] = change[2:]

                                change = [
                                    Graphs.ChangeType.ITEM_PROPERTY_CHANGED,
                                    "data",
                                    (
                                        data_change[0][0],
                                        data_change[1][0],
                                        None,
                                        None,
                                    ),
                                    (
                                        data_change[0][1],
                                        data_change[1][1],
                                        None,
                                        None,
                                    ),
                                ]
                            except KeyError:
                                if change[1] == "xdata":
                                    xdata = change[2:]
                                    ydata = None
                                else:
                                    xdata = None
                                    ydata = change[2:]
                                data_changes[state_index] = [xdata, ydata]
                                continue
                new_state.insert(0, [change_type, change])
            history_states[state_index][0] = new_state
        self._project_dict["history-states"] = history_states

    def _migrate_inserted_scale(self, scale_index: int) -> None:
        """Handle a new scale being inserted at scale_index."""
        figure_settings = self._project_dict["figure-settings"]
        for prefix in ("left", "right", "top", "bottom"):
            axis = prefix + "-scale"
            if figure_settings[axis] >= scale_index:
                figure_settings[axis] = figure_settings[axis] + 1

        for state_index, history_state in enumerate(
            self._project_dict["history-states"],
        ):
            for change_index, changeset in enumerate(history_state[0]):
                change_type, change = changeset
                if change_type != 4:
                    continue
                if change[0][-6:] != "-scale":
                    continue
                for i, val in enumerate(change[1:], 1):
                    if val >= scale_index:
                        self._project_dict["history-states"][state_index][0][
                            change_index][1][i] = val + 1


class ProjectDeserializor:
    """Validate and deserialize the project."""

    def __init__(
        self,
        project_dict: dict,
        parse_flags: Graphs.ProjectParseFlags,
    ):
        self.project_dict = project_dict
        self.parse_flags = parse_flags

    def deserialize(self) -> Graphs.Project:
        """Walk through the history states and construct a Project."""
        # Validate Figure Settings
        figure_settings_dict = {
            key.replace("-", "_"): val
            for (key, val) in self.project_dict["figure-settings"].items()
        }
        for key, val in figure_settings_dict.items():
            if key.endswith("_unit"):
                figure_settings_dict[key] = Graphs.Unit.from_name(val)
        self.figure_settings = Graphs.FigureSettings(**figure_settings_dict)

        # Validate items
        items = [
            Graphs.ItemCopy.deserialize(utilities.value_to_gvariant(item))
            for item in self.project_dict["data"]
        ]
        self.items = Graphs.items_from_copies(items)
        if items and not self.items:
            raise ProjectParseError(_("Invalid Item encountered."))

        # Validate view history
        view_history_states = self.project_dict["view-history-states"]
        view_history_pos = int(self.project_dict["view-history-position"])
        view_history_states = view_history_states[-100:]
        assert view_history_pos < 0
        view_history_pos = max(view_history_pos, -len(view_history_states))
        assert abs(view_history_pos) <= len(view_history_states)
        self.view_history_states = []
        for history_state in view_history_states:
            limits = Graphs.Limits.new(history_state)
            self.figure_settings.set_limits(limits)
            self.view_history_states.append(limits)
        self.view_history_pos = view_history_pos

        # Validate data history
        history_states = self.project_dict["history-states"]
        history_pos = int(self.project_dict["history-position"])
        history_states = history_states[-100:]
        assert history_pos < 0
        history_pos = max(history_pos, -len(history_states))
        assert abs(history_pos) <= len(history_states)
        self.data_history_pos = history_pos
        self.data_history_states = []

        # Walk to the newest history state
        while history_pos < -1:
            history_pos += 1
            for (change_type, change) in history_states[history_pos][0]:
                match change_type:
                    case Graphs.ChangeType.ITEM_PROPERTY_CHANGED:
                        index, prop, value = itemgetter(0, 1, 3)(change)
                        Graphs.tools_deserialize_property(
                            self.items[index],
                            prop,
                            utilities.value_to_gvariant(value),
                        )
                    case Graphs.ChangeType.ITEM_ADDED:

                        def callback(i):
                            return self.items[i]

                        variant = utilities.value_to_gvariant(change)
                        if variant is None:
                            msg = _("Invalid Item encountered.")
                            raise ProjectParseError(msg)
                        copy = Graphs.ItemCopy.deserialize(variant)
                        new_item = copy.instantiate(callback)
                        self.items.append(new_item)
                    case Graphs.ChangeType.ITEM_REMOVED:
                        self.items.pop(change[0])
                    case Graphs.ChangeType.ITEMS_SWAPPED:
                        self.items.insert(change[1], self.items.pop(change[0]))
                    case Graphs.ChangeType.FIGURE_SETTINGS_CHANGED:
                        Graphs.tools_deserialize_property(
                            self.figure_settings,
                            change[0],
                            utilities.value_to_gvariant(change[2]),
                        )

        # Verify and deserialize all history states
        for history_state in reversed(history_states):
            self._deserialize_history_state(history_state)

        return Graphs.Project.new(
            Graphs.FigureSettings(**figure_settings_dict),
            items,
            self.data_history_states,
            self.data_history_pos,
            self.view_history_states,
            self.view_history_pos,
        )

    def _deserialize_history_state(self, state):
        limits = Graphs.Limits.new(state[1])
        self.figure_settings.set_limits(limits)
        changes = []
        for change_type, change in reversed(state[0]):
            match change_type:
                case Graphs.ChangeType.ITEM_PROPERTY_CHANGED:
                    index, prop, old_value, new_value = change
                    old_value = utilities.value_to_gvariant(old_value)
                    assert old_value is not None
                    new_value = utilities.value_to_gvariant(new_value)
                    assert new_value is not None
                    item = self.items[index]
                    Graphs.tools_deserialize_property(
                        item,
                        prop,
                        new_value,
                    )
                    new_change = Graphs.DataHistoryPropertyChange.deserialize(
                        index,
                        item.find_property(prop),
                        old_value,
                        new_value,
                    )
                case Graphs.ChangeType.ITEM_ADDED:
                    self.items.pop()
                    variant = utilities.value_to_gvariant(change)
                    if variant is None:
                        msg = _("Invalid Item encountered.")
                        raise ProjectParseError(msg)
                    new_item = Graphs.ItemCopy.deserialize(variant)
                    new_change = Graphs.DataHistoryItemAdded.new(new_item)
                case Graphs.ChangeType.ITEM_REMOVED:
                    index, data = change

                    def callback(i, index=index):
                        if i > index:
                            i -= 1
                        return self.items[i]

                    variant = utilities.value_to_gvariant(data)
                    copy = Graphs.ItemCopy.deserialize(variant)
                    new_item = copy.instantiate(callback)
                    if new_item is None:
                        msg = _("Invalid Item encountered.")
                        raise ProjectParseError(msg)
                    self.items.insert(index, new_item)
                    new_change = Graphs.DataHistoryItemRemoved.new(
                        copy,
                        index,
                    )
                case Graphs.ChangeType.ITEMS_SWAPPED:
                    index2, index1 = change
                    self.items.insert(index2, self.items.pop(index1))
                    new_change = Graphs.DataHistoryItemsSwapped.new(
                        index1,
                        index2,
                    )
                case Graphs.ChangeType.FIGURE_SETTINGS_CHANGED:
                    prop, old_value, new_value = change
                    old_value = utilities.value_to_gvariant(old_value)
                    new_value = utilities.value_to_gvariant(new_value)
                    Graphs.tools_deserialize_property(
                        self.figure_settings,
                        prop,
                        old_value,
                    )
                    cls = Graphs.DataHistoryFigureSettingsChange
                    new_change = cls.deserialize(
                        self.figure_settings.find_property(prop),
                        old_value,
                        new_value,
                    )
            changes.insert(0, new_change)
        new_state = Graphs.DataHistoryState.new(limits, changes)
        self.data_history_states.insert(0, new_state)


def read_project_file(
    file: Gio.File,
    parse_flags: Graphs.ProjectParseFlags = Graphs.ProjectParseFlags.NONE,
) -> Graphs.Project:
    """Read a project dict from file and account for migration."""
    try:
        with gio_pyio.open(file, "rb") as wrapper:
            project_dict = json.load(wrapper)
    except UnicodeDecodeError:
        if not parse_flags & Graphs.ProjectParseFlags.ALLOW_LEGACY_MIGRATION:
            raise ProjectParseError("LEGACY_MIGRATION_DISALLOWED", False)
        try:
            project_dict = migrate.migrate_project(file)
        except Exception as e:
            raise ProjectParseError(_("Failed to do legacy migration")) from e
    except Exception as e:
        raise ProjectParseError(_("Failed to parse project file")) from e
    try:
        project_dict = ProjectMigrator(project_dict, parse_flags).migrate()
    except ProjectParseError:
        raise
    except Exception as e:
        raise ProjectParseError(_("Failed to migrate project")) from e
    try:
        return ProjectDeserializor(project_dict, parse_flags).deserialize()
    except ProjectParseError:
        raise
    except Exception as e:
        raise ProjectParseError(_("Failed to validate project")) from e


class ProjectSerializor:
    """Serialize the project."""

    def __init__(
        self,
        project: Graphs.Project,
    ):
        self.project = project

    def serialize(self) -> dict:
        """Serialize the project."""
        figure_settings = self.project.figure_settings()
        return {
            "version": Graphs.get_version(),
            "project-version": CURRENT_PROJECT_VERSION,
            "figure-settings": {
                spec.name: Graphs.tools_serialize_property(
                    figure_settings, spec.name,
                ).unpack()
                for spec in figure_settings.list_properties()
            },
            "data": [
                item.to_variant().unpack() for item in self.project.items()
            ],
            "history-states": [
                self._serialize_history_state(state)
                for state in self.project.data_history_states()
            ],
            "history-position": self.project.data_history_pos(),
            "view-history-states": [
                lims.values() for lims in self.project.view_history_states()
            ],
            "view-history-position": self.project.view_history_pos(),
        }

    @staticmethod
    def _serialize_history_state(state):
        changes = []
        for change in state.changes():
            if isinstance(change, Graphs.DataHistoryPropertyChange):
                new_change = (
                    change.index(),
                    change.spec().name,
                    change.old_variant().unpack(),
                    change.new_variant().unpack(),
                )
                change_type = Graphs.ChangeType.ITEM_PROPERTY_CHANGED
            elif isinstance(change, Graphs.DataHistoryItemAdded):
                new_change = change.item().to_variant().unpack()
                change_type = Graphs.ChangeType.ITEM_ADDED
            elif isinstance(change, Graphs.DataHistoryItemRemoved):
                item = change.item().to_variant().unpack()
                new_change = (change.index(), item)
                change_type = Graphs.ChangeType.ITEM_REMOVED
            elif isinstance(change, Graphs.DataHistoryItemsSwapped):
                # This was swapped in previous implementations
                new_change = (change.index2(), change.index1())
                change_type = Graphs.ChangeType.ITEMS_SWAPPED
            elif isinstance(change, Graphs.DataHistoryFigureSettingsChange):
                new_change = (
                    change.spec().name,
                    change.old_variant().unpack(),
                    change.new_variant().unpack(),
                )
                change_type = Graphs.ChangeType.FIGURE_SETTINGS_CHANGED
            changes.append((change_type, new_change))
        return changes, state.limits().values()


def save_project(file: Gio.File, project: Graphs.Project) -> None:
    """Save a project to a file."""
    project_dict = ProjectSerializor(project).serialize()
    with gio_pyio.open(file, "wt") as wrapper:
        json.dump(
            project_dict,
            wrapper,
            indent=None,
            sort_keys=True,
        )
