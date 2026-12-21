# Supabase schema workflow

The active migration history starts at the production baseline created on
2026-12-19. Earlier migrations are retained in
`migrations_legacy_pre_baseline/` for reference only and must not be moved back
into `migrations/`.

## Environments

- Production: `fzwybliiubkynnjlvsmm`
- Staging: `ihzovljjzimxuxlznjml`

Both environments must report the same active migration versions before an
application release.

## Making a database change

1. Create a new timestamped SQL file in `migrations/`.
2. Apply it to staging and run the product checks.
3. Compare staging with the intended schema.
4. Apply the same migration file to production.
5. Confirm `supabase migration list` matches in both environments.

Do not make an unrecorded SQL change in the dashboard. Emergency repair SQL
belongs in `operations/`, followed by a migration or a new reviewed baseline so
the repository remains the source of truth.

The two operations dated 2026-12-19 are historical records of repairs that were
already applied before the baseline was captured. Do not run them again.

## Baseline verification

The current baseline is split into schema and role privileges. The production
schema dump must match `baselines/20261219_production_public.sql` and
`migrations/202612190001_production_schema_baseline.sql` byte for byte:

```sh
supabase db dump --remote=fzwybliiubkynnjlvsmm --schema public \
  --file /tmp/zashipao-production-public.sql
shasum -a 256 \
  supabase/baselines/20261219_production_public.sql \
  supabase/migrations/202612190001_production_schema_baseline.sql \
  /tmp/zashipao-production-public.sql
```

All three hashes must match. Staging and production dumps may include different
`pg_attver` metadata and may order equivalent `GRANT` statements differently;
ignore those representation-only differences when reviewing environment drift.

The migration ledger in both environments must contain exactly the active
baseline versions:

```sh
supabase migration list --remote=fzwybliiubkynnjlvsmm
supabase migration list --remote=ihzovljjzimxuxlznjml
```
