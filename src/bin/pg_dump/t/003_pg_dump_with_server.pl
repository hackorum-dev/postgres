
# Copyright (c) 2021-2026, PostgreSQL Global Development Group

use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

my $tempdir = PostgreSQL::Test::Utils::tempdir;

my $node = PostgreSQL::Test::Cluster->new('main');
my $port = $node->port;

$node->init;
$node->start;

#########################################
# Verify that dumping foreign data includes only foreign tables of
# matching servers

$node->safe_psql('postgres', "CREATE FOREIGN DATA WRAPPER dummy");
$node->safe_psql('postgres', "CREATE SERVER s0 FOREIGN DATA WRAPPER dummy");
$node->safe_psql('postgres', "CREATE SERVER s1 FOREIGN DATA WRAPPER dummy");
$node->safe_psql('postgres', "CREATE SERVER s2 FOREIGN DATA WRAPPER dummy");
$node->safe_psql('postgres', "CREATE FOREIGN TABLE t0 (a int) SERVER s0");
$node->safe_psql('postgres', "CREATE FOREIGN TABLE t1 (a int) SERVER s1");

command_fails_like(
	[
		"pg_dump",
		'--port' => $port,
		'--include-foreign-data' => 's0',
		'postgres'
	],
	qr/foreign-data wrapper \"dummy\" has no handler\r?\npg_dump: detail: Query was: .*t0/,
	"correctly fails to dump a foreign table from a dummy FDW");

command_ok(
	[
		"pg_dump",
		'--port' => $port,
		'--data-only',
		'--include-foreign-data' => 's2',
		'postgres'
	],
	"dump foreign server with no tables");

# These grants can be made using an independent source of ADMIN OPTION that
# is subsequently revoked. The final state cannot be replayed by ordering the
# surviving GRANTs alone.
$node->safe_psql(
	'postgres', q{
	CREATE ROLE regress_group;
	CREATE ROLE regress_a;
	CREATE ROLE "regress_b$grants$";
	CREATE ROLE regress_c;
	GRANT regress_group TO regress_a WITH ADMIN OPTION;
	GRANT regress_group TO "regress_b$grants$" WITH ADMIN OPTION GRANTED BY regress_a;
	GRANT regress_group TO "regress_b$grants$" WITH ADMIN OPTION;
	GRANT regress_group TO regress_a WITH ADMIN OPTION GRANTED BY "regress_b$grants$";
	GRANT regress_group TO regress_c WITH ADMIN OPTION, INHERIT FALSE;
	GRANT regress_group TO regress_c WITH ADMIN OPTION, SET FALSE GRANTED BY regress_a;
	GRANT regress_group TO "regress_b$grants$" WITH ADMIN OPTION GRANTED BY regress_c;
	REVOKE regress_group FROM "regress_b$grants$" GRANTED BY CURRENT_USER;
	REVOKE ADMIN OPTION FOR regress_group FROM regress_c GRANTED BY CURRENT_USER;
});

my $roles_file = "$tempdir/roles.sql";
$node->command_ok(
	[ 'pg_dumpall', '--roles-only', '--file', $roles_file ],
	'dump circular ADMIN grants');

my $memberships = q{
	SELECT member::regrole::text, grantor::regrole::text,
		admin_option, inherit_option, set_option
	FROM pg_auth_members WHERE roleid = 'regress_group'::regrole
	ORDER BY 1, 2};
my $expected = $node->safe_psql('postgres', $memberships);

my $restored = PostgreSQL::Test::Cluster->new('restored');
$restored->init;
$restored->start;
# initdb already created the bootstrap superuser in the destination.
my $bootstrap_create =
  $node->safe_psql('postgres', q{SELECT format('CREATE ROLE %I;', current_user)});
my $dump = slurp_file($roles_file);
$dump =~ s/^\Q$bootstrap_create\E$//m or die 'missing bootstrap role in dump';
$restored->safe_psql('postgres', "BEGIN;\n$dump\nROLLBACK;");
is($restored->safe_psql('postgres',
		q{SELECT count(*) FROM pg_roles WHERE rolname = 'regress_group'}),
	0, 'restoring circular grants respects an outer transaction');
$restored->safe_psql('postgres', $dump);
is($restored->safe_psql('postgres', $memberships),
	$expected, 'restore preserves circular grants, grantors, and grant options');

done_testing();
