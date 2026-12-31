# ADR-0004: The no-Python boundary ruling — hard boundary, enforced by pipeline check; the Python plugin ecosystem escalates, it does not port

- **Status:** Accepted (2026-12-31)
- **Deciders:** solution-architect@cell/foundation-services (Keystone), kanban t_17358e25
- **Baseline:** ADR-0001 pin (d8778557d325ba4ad5c7da02ec9717c7e7b72e66)

## Context

eHermes carries a hard boundary: **no Python anywhere** — no generated stubs, no vendored `.py`, no Python in test harnesses or build scripts. Upstream v1.1.2 is Python throughout, and several capabilities are *structurally* Python: the plugin SDK is Python-only (`hermes_sdk/__init__.py` "Public Python declarations for Hermes plugins", `hermes_sdk/py.typed`; manager `hermes_cli/plugins.py` with `register(ctx)`), memory providers implement a Python ABC (`agent/memory_provider.py`), model-provider and platform-adapter plugins are Python modules, and RPC wire contracts are declared in Pydantic and generated to TypeScript (`tui_gateway/contracts/`). The task instruction is explicit: call out any capability that cannot be expressed without Python and **escalate rather than smuggle it in**. DCS r1 R5 (proposal, unratified) already whitelists Erlang+Rust for deterministic code — this ruling is consistent with, and does not wait on, that proposal.

## Decision

1. **Boundary rule:** the eHermes tree contains zero `.py` files, zero Python in build/test/CI scripts, zero generated-Python stubs. Enforced by a pipeline check that fails the build on any Python artefact (build leg t_c9fe8ef1 owns the check; acceptance leg t_fdf417fb independently re-runs it — maker ≠ verifier, org:D-058).
2. **Allowed non-Erlang processes:** external binaries and services reached over wire protocols or ports (MCP servers over stdio/HTTP, browser-harness over CDP, arr APIs over HTTP, whisper-class engines over port/HTTP). These are *not* Python-in-the-tree; the boundary governs the eHermes repo, and upstream's own architecture already treats these as external (`tools/mcp/manager.py`, `browser/launcher.py`).
3. **Pydantic contracts → hand-written Erlang records + typespecs.** No code generation from Python. The TUI/desktop wire contract is re-declared as Erlang typespecs in `ehr_gateway`'s JSON-RPC surface; TS renderers (if ever revived) are external clients, out of tree.
4. **ESCALATION (change request to principal, recorded here, not silently resolved):** upstream's third-party plugin ecosystem is Python-only and cannot be expressed inside the boundary. eHermes v1 ships the built-in surfaces as Erlang (`ehermes_tool`, `ehermes_channel`, `ehermes_model`, `ehermes_plugin` with an Erlang-module plugin form); parity for *third-party Python plugins* is out of scope for v1 and requires either (a) Erlang re-implementations per plugin, or (b) MCP bridging of the plugin's function as an external server. The estate's own consumed surface (service-map consumers register) is built-in-tool level (arr skills, firecrawl/searxng, comfyui, telegram-notify, kubectl RBAC) — all expressible under rules 1–2 — so the ruling does not block the parity mandate; it blocks only hypothetical Python-plugin parity.
5. **Skills:** SKILL.md files are data (markdown), language-neutral — they port as-is. Skill *scripts* run as external processes (rule 2). Skill authoring standards are re-expressed as Erlang-side validation, not Python test harnesses.

## Options considered

1. **Python FFI / port driver for plugin parity.** Rejected: smuggles a Python runtime dependency through the back door; violates the boundary's purpose (one language to read, one toolchain to verify).
2. **Generate Erlang stubs from Python SDK.** Rejected: generated stubs are explicitly barred; also freezes upstream's Python API shape into eHermes forever.
3. **Bridge every Python plugin via MCP at runtime.** Rejected for v1 as default: unbounded external-process surface with no admission control; allowed case-by-case under rule 4(b) with catalog sha pins (upstream precedent: `plugin-catalog/*.yaml` 40-hex SHA pins).

## Consequences

- Pipeline check is a build gate AND an acceptance-suite check (two seats, per D-058).
- The escalation in rule 4 is a named change request; if the principal rules otherwise, this ADR is superseded by a new numbered ADR — never edited in place.
- Acceptance leg's "1.1 capability parity map" check derives from the design-doc inventory rows marked `convert`/`change`; rows marked `escalate` are expected-red until ruled, and the suite must say so rather than fail silently.