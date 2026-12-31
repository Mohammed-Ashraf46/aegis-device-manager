# ADR 0001 — Monorepo with two Flutter apps and shared packages

Status: accepted (2026-12-25)

## Context
We need a managed-device app and an admin app that share domain rules and visual language, with separate app IDs and build pipelines.

## Decision
One repository with `apps/device_app`, `apps/admin_app`, `packages/domain` (pure Dart, no Flutter) and `packages/design_system`. Domain logic (state machine, pairing, validators) lives in `packages/domain` so it can be unit tested without a widget tree and mirrored 1:1 in SQL.

## Consequences
- Shared logic is tested once; both apps depend on it by path.
- Two APKs with distinct application IDs (`com.aegis.device_app`, `com.aegis.admin_app`).
