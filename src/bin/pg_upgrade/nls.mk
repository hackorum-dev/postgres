# src/bin/pg_upgrade/nls.mk
CATALOG_NAME     = pg_upgrade
GETTEXT_FILES    = $(FRONTEND_COMMON_GETTEXT_FILES) \
                   check.c \
                   controldata.c \
                   dump.c \
                   exec.c \
                   file.c \
                   function.c \
                   info.c \
                   multixact_read_v18.c \
                   multixact_rewrite.c \
                   option.c \
                   parallel.c \
                   pg_upgrade.c \
                   relfilenumber.c \
                   server.c \
                   slru_io.c \
                   tablespace.c \
                   task.c \
                   util.c \
                   version.c \
                   ../../common/exec.c \
                   ../../common/fe_memutils.c \
                   ../../common/file_utils.c \
                   ../../common/restricted_token.c \
                   ../../common/rmtree.c \
                   ../../common/stringinfo.c \
                   ../../common/username.c \
                   ../../common/wait_error.c \
                   ../../fe_utils/option_utils.c \
                   ../../fe_utils/string_utils.c \
                   ../../fe_utils/version.c
GETTEXT_TRIGGERS = $(FRONTEND_COMMON_GETTEXT_TRIGGERS) \
                   pg_log:2 \
                   prep_status \
                   prep_status_progress \
                   report_status:2
GETTEXT_FLAGS    = $(FRONTEND_COMMON_GETTEXT_FLAGS) \
                   pg_log:2:c-format \
                   prep_status:1:c-format \
                   prep_status_progress:1:c-format \
                   report_status:2:c-format
