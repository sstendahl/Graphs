# SPDX-License-Identifier: GPL-3.0-or-later
check_pytest = run_command([python, '-c', 'import pytest'],
  check: false,
)
if check_pytest.returncode() == 0
  test('Run Python test suite', python,
       args: ['-m', 'pytest', meson.current_source_dir()],
    depends: [graphs_lib, graphs_typelib, c_module],
        env: devenv,
  )
endif

test_deps = [
  gobject_dep,
  gtk_dep,
  adwaita_dep,
  m_dep,
]
test_env = [
 'G_TEST_SRCDIR=@0@'.format(meson.current_source_dir()),
 'G_TEST_BUILDDIR=@0@'.format(meson.current_build_dir()),
]

tests = {
  'Test Math Evaluation': 'test_math_evaluation',
  'Test Date Parsing': 'test_date_parsing',
  'Test Vector': 'test_vector',
}

foreach name, test : tests
  test(name,
    executable(test, files(test + '.vala'),
             dependencies: test_deps,
                link_with: graphs_lib,
      include_directories: source_include,
                   c_args: ['-w'], # suppress vala generated c warnings
         build_by_default: false,
    ),
    protocol: 'tap',
         env: test_env,
  )
endforeach