# ADR 0006 — Android-first MVP, no broad storage permission

Status: accepted

## Context
Scoped storage and document pickers differ per platform; requesting broad storage access would violate the least-privilege goal.

## Decision
Ship Android first (minSdk 24, target/compile SDK 36). File access goes through the system document picker and the app's own vault directory only. No `MANAGE_EXTERNAL_STORAGE` or broad storage permissions are requested.

## Consequences
- iOS and Windows need a separate feasibility review.
- Import/export is explicit and user-driven.
