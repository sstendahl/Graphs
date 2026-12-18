# SPDX-License-Identifier: GPL-3.0-or-later
project('Graphs', 'c', 'vala',
          version: '2.1.0',
    meson_version: '>= 1.10.0',
  default_options: ['warning_level=2', 'werror=false'],
          license: 'GPL-3.0-or-later',
    license_files: ['LICENSE'],
)

cc = meson.get_compiler('c')
valac = meson.get_compiler('vala')

devenv = environment()
devenv.prepend('PYTHONPATH', meson.current_source_dir())
devenv.prepend('PYTHONPATH', meson.current_build_dir())

application_id = 'se.sjoerd.Graphs'
copyright = '2022 - 2026'
homepage_url = 'https://apps.gnome.org/Graphs/'
vcs_url = 'https://gitlab.gnome.org/World/Graphs'
issue_url = vcs_url + '/issues'
help_url = 'https://help.gnome.org/graphs/'
translation_url = 'https://l10n.gnome.org/module/Graphs/'
contribute_url = 'https://welcome.gnome.org/app/Graphs/'

i18n = import('i18n')
gnome = import('gnome')
python = import('python').find_installation('python3',
  modules: [
    'numpy',
    'scipy',
    'matplotlib',
    'sympy',
    'gio_pyio'
  ],
)

glib_dep = dependency('glib-2.0')
gobject_dep = dependency('gobject-2.0')
gio_dep = dependency('gio-2.0')
gtk_dep = dependency('gtk4')
adwaita_dep = dependency('libadwaita-1', version: '>= 1.8.0')
sqlite_dep = dependency('sqlite3')
xml_dep = dependency('libxml-2.0')
gsf_dep = dependency('libgsf-1')
python_dep = python.dependency(embed: true)
pygobject_dep = dependency('pygobject-3.0')
openmp_dep = dependency('openmp')
m_dep = cc.find_library('m')
posix_dep = valac.find_library('posix')
numpy_dep = declare_dependency(
  include_directories: include_directories(run_command(
    python, ['-c', 'import numpy; print(numpy.get_include())'],
    check: true,
  ).stdout().strip())
)

prefix = get_option('prefix')
datadir = get_option('datadir')
bindir = join_paths(prefix, get_option('bindir'))
libdir = get_option('libdir')
version = meson.project_version()
pkgdatadir = join_paths(prefix, datadir, 'graphs')
localedir = join_paths(prefix, get_option('localedir'))
mandir = join_paths(prefix, get_option('mandir'))
debug = get_option('buildtype') == 'debug'
gettext_package = 'graphs'
is_linux = host_machine.system() == 'linux'

if debug
  version += '-' + run_command('git', 'rev-parse', '--short', 'HEAD', check: true).stdout().strip()
  add_project_arguments(['--define=DEBUG'], language: 'vala')
  add_project_arguments(['-DDEBUG'], language: 'c')
endif

if is_linux
  add_project_arguments(['--define=LINUX'], language: 'vala')
endif

conf = configuration_data()
conf.set('APPLICATION_ID', application_id)
conf.set('GETTEXT_PACKAGE', gettext_package)
conf.set('COPYRIGHT', copyright)
conf.set('BINDIR', bindir)
conf.set('LOCALEDIR', localedir)
conf.set('PKGDATADIR', pkgdatadir)
conf.set('HOMEPAGE_URL', homepage_url)
conf.set('VCS_URL', vcs_url)
conf.set('ISSUE_URL', issue_url)
conf.set('HELP_URL', help_url)
conf.set('TRANSLATION_URL', translation_url)
conf.set('CONTRIBUTE_URL', contribute_url)
conf.set('VERSION', version)

add_project_arguments (
  '-DGETTEXT_PACKAGE="' + gettext_package + '"',
  language: 'c'
)

subdir('data')
subdir('help')
subdir('graphs')
subdir('po')
subdir('tests')

meson.add_devenv(devenv)

gnome.post_install(
     glib_compile_schemas: true,
    gtk_update_icon_cache: true,
  update_desktop_database: is_linux,
     update_mime_database: true,
)
