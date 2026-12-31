# ADR 0005 — Screen sharing only through official OS consent APIs, behind a feature flag

Status: accepted

## Context
Remote support must be visible and consensual; silent capture is out of scope.

## Decision
The device app talks to a thin Android MethodChannel that can only launch the official MediaProjection consent dialog. Capture never starts without approval, the UI shows a persistent indicator with a stop control, and the whole path is gated by `ENABLE_SCREEN_SHARE` (default off). Camera/mic are user-initiated with visible recording state.

## Consequences
- Feature is a prototype; platform differences (iOS/Windows) are out of scope for the MVP.
- No background activation path exists in the codebase.
