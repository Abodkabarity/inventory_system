-- Scanner project INSERT/UPDATE evaluates this immutable expression-index
-- helper as the caller. It only converts supplied timestamps to a Dubai month;
-- it reads no data and confers no project, month or item access.
-- Keep all other private helpers/tables and the existing RLS/lock guards intact.
grant execute on function branch_near_expiry_private.period(timestamptz,timestamptz)
  to authenticated;
