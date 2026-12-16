# Copyright (c) 2026, PostgreSQL Global Development Group

test_read_stream_hints_sources = files(
  'test_read_stream_hints.c',
)

if host_system == 'windows'
  test_read_stream_hints_sources += rc_lib_gen.process(win32ver_rc, extra_args: [
    '--NAME', 'test_read_stream_hints',
    '--FILEDESC', 'test_read_stream_hints - test code for read stream hit hints',])
endif

test_read_stream_hints = shared_module('test_read_stream_hints',
  test_read_stream_hints_sources,
  kwargs: pg_test_mod_args,
)
test_install_libs += test_read_stream_hints

test_install_data += files(
  'test_read_stream_hints.control',
  'test_read_stream_hints--1.0.sql',
)

tests += {
  'name': 'test_read_stream_hints',
  'sd': meson.current_source_dir(),
  'bd': meson.current_build_dir(),
  'regress': {
    'sql': [
      'test_read_stream_hints',
    ],
    # The test attaches an injection point, visible to the whole server
    'runningcheck': false,
  },
}
