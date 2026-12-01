# Copyright (c) 2026, PostgreSQL Global Development Group

# Check that brin_getinsertbuffer() locks a newly extended page before it
# initializes it after finding that the old page became a revmap page.
#
# brin_doupdate() does not hold a lock on the old tuple's page until
# brin_getinsertbuffer() locks it.  In between, a revmap extension can move the
# tuple away and reinitialize the page as a revmap page.  If
# brin_getinsertbuffer() has already extended the index for the new tuple, it
# then initializes that page without the exclusive content lock that
# MarkBufferDirty() requires.  Only assertion-enabled builds detect this.

use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

plan skip_all => 'Injection points not supported by this build'
  unless $ENV{enable_injection_points} eq 'yes';

my $node = PostgreSQL::Test::Cluster->new('main');
$node->init;
$node->append_conf(
	'postgresql.conf', q{
autovacuum = off
restart_after_crash = on
});
$node->start;

plan skip_all => 'Extension injection_points not installed'
  unless $node->check_extension('injection_points');

# The free space map records a BRIN page in category 254 at most, because the
# page has less than MaxFSMRequestSize free.  A larger request needs category
# 255, so it always extends the index.  With smaller pages, the largest BRIN
# tuple does not reach that category.
my $block_size = $node->safe_psql('postgres', 'SHOW block_size');
if ($block_size < 8192)
{
	$node->stop;
	plan skip_all => 'test requires BLCKSZ of at least 8192';
}
note 'assertions are disabled, so the missing lock is not detected'
  if $node->safe_psql('postgres', 'SHOW debug_assertions') ne 'on';

# One row per heap page, with room to keep an updated row on its page.  The
# summaries of ranges 0 to 2 are on index block 2, the first block the revmap
# will need when it grows.
my $wide_len = $block_size - 72;
$node->safe_psql(
	'postgres', q{
CREATE EXTENSION injection_points;
CREATE EXTENSION pageinspect;
CREATE FUNCTION wide_value(len int) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
	SELECT left(string_agg(encode(sha256(i::text::bytea), 'base64'), ''
						   ORDER BY i), len)
	FROM generate_series(1, len / 44 + 1) i
$$;
CREATE TABLE t (a int, b text COLLATE "C", pad text STORAGE PLAIN)
	WITH (fillfactor = 10);
INSERT INTO t SELECT i, '', repeat('x', 500) FROM generate_series(0, 2) i;
CREATE INDEX idx ON t USING brin (b) WITH (pages_per_range = 1);
});

# A summary from '' to the wide value cannot be compressed, and no existing
# page can be recorded with enough free space for it.
is( $node->safe_psql(
		'postgres', qq{
CREATE TABLE probe (b text COLLATE "C");
INSERT INTO probe VALUES (''), (wide_value($wide_len));
CREATE INDEX probe_idx ON probe USING brin (b) WITH (pages_per_range = 1);
SELECT special - upper > $block_size / 256 * 254
FROM page_header(get_raw_page('probe_idx', 2));
}),
	't',
	'widened summary is larger than any recorded free space');

# Make the heap long enough that summarizing its last range needs a second
# revmap page.
my $ranges = $node->safe_psql('postgres',
	q{SELECT count(*) FROM brin_revmap_data(get_raw_page('idx', 1))});
$node->safe_psql('postgres',
	"INSERT INTO t SELECT i, '', repeat('x', 500) FROM generate_series(3, $ranges) i"
);

# Pause the update of range 1 after it decided the summary must move, but
# before it locks the old page again.
my $updater = $node->background_psql('postgres', on_error_stop => 0);
$updater->query_safe(
	q{
SELECT injection_points_set_local();
SELECT injection_points_attach('brin-doupdate-before-getinsertbuffer', 'wait');
});
$updater->query_until(
	qr/^updating$/m, qq{
\\echo updating
UPDATE t SET b = wide_value($wide_len) WHERE a = 1;
\\echo updated
});
$node->wait_for_event('client backend',
	'brin-doupdate-before-getinsertbuffer');

# Meanwhile, extend the revmap over block 2.  This moves the range 1 summary.
is( $node->safe_psql(
		'postgres', "SELECT brin_summarize_range('idx', $ranges)"),
	'1',
	'summarized the range that needs a second revmap page');
is( $node->safe_psql(
		'postgres', q{SELECT brin_page_type(get_raw_page('idx', 2))}),
	'revmap',
	'the old page of the paused update became a revmap page');

# A crash can also terminate the waking session, so ignore its result.
my $log_offset = -s $node->logfile;
$node->psql(
	'postgres', q{
SELECT injection_points_detach('brin-doupdate-before-getinsertbuffer');
SELECT injection_points_wakeup('brin-doupdate-before-getinsertbuffer');
});

# If the update's psql loses its connection instead of finishing, wait for the
# server to reinitialize after the crash.
if ($updater->query_until(qr/^updated$/m, '') !~ /^updated$/m)
{
	$node->wait_for_log(qr/database system is ready to accept connections/,
		$log_offset);
}

ok(!$node->log_contains(qr/TRAP:|terminated by signal/, $log_offset),
	'no backend failed an assertion or crashed');
is($node->safe_psql('postgres', 'SELECT length(b) FROM t WHERE a = 1'),
	$wide_len, 'the update was committed');

eval { $updater->quit; };
$node->stop;

done_testing();
