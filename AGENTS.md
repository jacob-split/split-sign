# Agent Instructions

## Codex Runtime Contract

Select skills for the actual workflow. Load the relevant entrypoint and only the supporting references needed for the affected component. A typo or documentation fix does not require deployment, database or design playbooks; optional workflows add no approval gate.

Surface Linux is the primary local development and execution environment for this repository. The authoritative local checkout is `/home/jacob/Split/src/split-sign`; do not redirect normal work to retired Gizmo/Ubuntu paths or stale macOS checkouts. The Mac remains an Apple-specific/user-facing peer when a task genuinely requires macOS.

Current conversation and live source/runtime state are authoritative. For substantive work, use GEE `continuity_start` with catalog project `split-sign`; use GEE native Continuity for current durable work, and use Deja only as historical evidence. Use the current Messages, Insight, Portal, and Signature sources for operational retrieval. Use retained Macro APIs only when the current workflow explicitly requires them or as historical evidence; read originating services directly for current facts. Do not recreate GBrain or another retired duplicate memory/indexing layer. In Codex Cloud, run `bash .codex/cloud-setup.sh` when expected local config or skills are missing.

Cloud setup installs a deliberate Cloud policy while keeping repository instructions and skills at repository scope. It validates and preserves unrelated configuration, authentication and model choices; it does not copy a live runtime home or establish new private-network membership.

## Split Sign Runtime

This repository contains Split signing/document workflow code. Treat document generation, signing links, merchant/customer data, webhooks, and production credentials as sensitive production behavior.

Inspect existing Rails conventions before editing, run focused tests for touched code, and verify production-bound behavior against the actual runtime path named by Jacob. Do not mutate merchant/customer state or send live document workflows unless Jacob explicitly approves live execution in the active thread.

For Docker-backed request specs, use `python3 script/isolated_agent_request_test.py [spec ...]` (`--smoke` verifies only the isolated database and lifecycle). It creates labelled, unique fixtures with temporary database storage, preserves the spec result, and tears down only captured IDs. Do not recreate the unlabelled `agent-stack-sign-test-*` harness or force-remove production-named containers. Watch excludes only the exact fixture namespace plus both ownership labels; unlabelled crashes remain monitored.

Before changing merchant portal document sync, Control Plane `merchant_documents` writeback, signed-document completion state, Portal template release and stage selection, or Split Signature agent discovery, read `docs/split-sign-continuity.md`.

Current machine-readable discovery surfaces:

- `/.well-known/agent.json`
- `/.well-known/agent-card.json`
- `/api/agent/capabilities`
- `/api/agent/readiness.json`
- `/api/agent/openapi.json`

Public agent actions are intentionally blocked for live signing/document mutations until an action has authenticated execution, risk metadata, and proof fields.

## Funding Agreement Preparation

Before preparing or changing a merchant funding agreement, read
`docs/funding-agreement-operator-guide.md` for Jacob's approved field meanings,
defaults, preservation rules and state-disclosure review requirements.

