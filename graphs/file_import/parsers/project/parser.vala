// SPDX-License-Identifier: GPL-3.0-or-later
namespace Graphs {
    /**
     * Reader class for parsing Graphs project files
     */
    public class ProjectParser : Parser {
        private const string[] PROJECT_FILE_SUFFIXES = {"graphs", null};

        public ProjectParser () {
            Object (
                name: "project",
                ui_name: C_("import-mode", "Project"),
                filetype_name: C_("file-filter", "Graphs Project File"),
                file_suffixes: PROJECT_FILE_SUFFIXES
            );
        }

        public override ItemList parse (ImportSettings settings, StyleParameters style) throws ParseError {
            try {
                var project = PythonHelper.load_project (settings.file);
                return new ItemList.take (items_from_copies (project.items ()));
            } catch (ProjectParseError e) {
                throw new ParseError.INVALID (e.message);
            }
        }
    }
}
