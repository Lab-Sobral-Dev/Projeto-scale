# Papéis e extensões criados na 1ª subida do ind_db.
assert_eq "t" "$(sql postgres "select rolcanlogin from pg_roles where rolname='ind_autenticador'")" "autenticador faz login"
assert_eq "f" "$(sql postgres "select rolcanlogin from pg_roles where rolname='ind_leitor'")" "leitor não faz login"
assert_eq "f" "$(sql postgres "select rolcanlogin from pg_roles where rolname='ind_dono'")" "dono não faz login"
assert_eq "t" "$(sql postgres "select pg_has_role('ind_autenticador','ind_leitor','member')")" "autenticador pode virar leitor"
assert_eq "f" "$(sql postgres "select rolinherit from pg_roles where rolname='ind_autenticador'")" "autenticador NOINHERIT"
assert_eq "1" "$(sql postgres "select count(*) from pg_db_role_setting s join pg_roles r on r.oid=s.setrole where r.rolname='ind_autenticador' and 'default_transaction_read_only=on' = any(s.setconfig)")" "autenticador read-only"
assert_eq "pgcrypto" "$(sql postgres "select extname from pg_extension where extname='pgcrypto'")" "pgcrypto no banco postgres"
