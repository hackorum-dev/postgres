# src/test/modules/test_read_stream_hints/Makefile

MODULE_big = test_read_stream_hints
OBJS = \
	$(WIN32RES) \
	test_read_stream_hints.o
PGFILEDESC = "test_read_stream_hints - test code for read stream hit hints"

EXTENSION = test_read_stream_hints
DATA = test_read_stream_hints--1.0.sql

REGRESS = test_read_stream_hints

# The test attaches an injection point, which is visible to every backend of
# the server, so it must not run against an existing installation.
NO_INSTALLCHECK = 1

ifdef USE_PGXS
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
else
subdir = src/test/modules/test_read_stream_hints
top_builddir = ../../../..
include $(top_builddir)/src/Makefile.global
include $(top_srcdir)/contrib/contrib-global.mk
endif
