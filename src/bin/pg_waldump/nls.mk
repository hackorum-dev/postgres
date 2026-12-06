# src/bin/pg_waldump/nls.mk
CATALOG_NAME     = pg_waldump
GETTEXT_FILES    = $(FRONTEND_COMMON_GETTEXT_FILES) \
                   archive_waldump.c \
                   pg_waldump.c \
                   xlogreader.c \
                   xlogstats.c \
                   ../../common/fe_memutils.c \
                   ../../common/file_utils.c \
                   ../../common/rmtree.c \
                   ../../common/stringinfo.c \
                   ../../fe_utils/astreamer_gzip.c \
                   ../../fe_utils/astreamer_lz4.c \
                   ../../fe_utils/astreamer_tar.c \
                   ../../fe_utils/astreamer_zstd.c
GETTEXT_TRIGGERS = $(FRONTEND_COMMON_GETTEXT_TRIGGERS) \
                   report_invalid_record:2
GETTEXT_FLAGS    = $(FRONTEND_COMMON_GETTEXT_FLAGS) \
                   report_invalid_record:2:c-format
