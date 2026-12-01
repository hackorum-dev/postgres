# Copyright (c) 2022-2026, PostgreSQL Global Development Group

tests += {
  'name': 'brin',
  'sd': meson.current_source_dir(),
  'bd': meson.current_build_dir(),
  'isolation': {
    'specs': [
      'summarization-and-inprogress-insertion',
    ],
  },
  'tap': {
    'env': {
      'enable_injection_points': get_option('injection_points') ? 'yes' : 'no',
    },
    'tests': [
      't/01_workitems.pl',
      't/02_wal_consistency.pl',
      't/04_desummarize_lock_order.pl',
      't/05_interrupted_evacuation.pl',
      't/06_extend_after_evacuation.pl',
    ],
  },
}
