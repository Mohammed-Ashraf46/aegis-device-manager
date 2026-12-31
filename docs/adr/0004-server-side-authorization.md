# ADR 0004 — Authorization is enforced in PostgreSQL RLS and Storage policies

Status: accepted

## Context
Clients cannot be trusted with role or owner IDs.

## Decision
Every exposed table has RLS enabled. Policies derive identity from `auth.uid()`; `profiles.role` is never accepted from the client. Storage objects are scoped by owner and explicit grants; downloads use short-lived signed URLs with quotas. The Flutter apps only ever embed the public anon key.

## Consequences
- Cross-tenant access is denied at the database and storage layers, and covered by `supabase/tests/rls_test.sql`.
- The service-role key stays on the server.
