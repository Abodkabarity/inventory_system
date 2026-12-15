-- claim_id is a rotating device fencing token, not an immutable parent key.
-- Retain old plan evidence without following a new session via ON UPDATE CASCADE.
set local lock_timeout='5s';
set local statement_timeout='15s';
alter table mobile_picking_private.shared_preparation_capacity
 drop constraint shared_preparation_capacity_claim_id_fkey;
comment on column mobile_picking_private.shared_preparation_capacity.claim_id is
 'Immutable originating claim token. Intentionally not an FK to rotating category_claims.claim_id; existing ownership guards and active-claim joins fence use. Historical plans never migrate to a new claim.';
