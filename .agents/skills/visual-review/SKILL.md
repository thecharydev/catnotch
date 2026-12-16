---
name: visual-review
description: Visual representation review after grilling with docs (shared-understanding confirmation) or after creating a spec, before implementing. Use to visually compare your understanding against the spec and catch mismatches before writing code.
---

# Visual Review

Produce a visual representation of the agreed design and spec before any implementation begins, so the user can compare their mental model against what the spec actually says.

Do not edit application code or create implementation tickets while running this skill.

## Process

### 1. Gather the baseline

Read the sources that represent both sides of the comparison:

- **Conversation / grilling decisions**: What was agreed during `grill-with-docs` / `grilling` and confirmed as shared understanding.
- **Spec**: Any spec produced from the session (a spec path passed by the user, `docs/specs/*.md`, or the issue created by `/to-spec`). If no spec file exists yet, use the agreed design and ADRs as the plan side.
- **Domain docs**: `GLOSSARY.md` (or `GLOSSARY-MAP.md`) and relevant `docs/adr/` entries so all labels use the project's canonical terms.

Done when you have both the user's stated intent and the written spec/plan in view.

### 2. Render the visual representation

Choose the clearest visual formats for the feature and environment (Mermaid `flowchart`, `sequenceDiagram`, `stateDiagram-v2`, `erDiagram`; ASCII/box wireframes for UI geometry; or an interactive HTML/SVG visual when supported and helpful):

1. **End-to-end flow**: Trigger through completion on the happy path, plus key error, empty, and edge-case branches.
2. **State & seam boundaries**: Lifecycle states and valid transitions (if stateful), data flow, and which module/seam owns each responsibility.
3. **UI & interaction states** (when UI is in scope): Layout sketch, states (empty, loading, active, error), and transitions/animations.

Keep diagrams focused on decisions, boundaries, and behavior—omit boilerplate and line-by-line code details.

Done when every core flow, state transition, seam boundary, and UI surface in the spec is represented visually.

### 3. Compare understanding vs. spec

Present a concise side-by-side check right below the diagrams:

| Area | Your understanding (from grilling) | What the spec says | Match / Watch-out |
|---|---|---|---|
| Core behavior / flows | ... | ... | Match / Gap / Assumption |
| Scope & out-of-scope | ... | ... | ... |
| Seams / data boundaries | ... | ... | ... |
| Edge cases & failure modes | ... | ... | ... |

Call out explicitly:
- Any **assumptions** the spec makes that were not explicitly decided in the interview.
- Any **contradictions or drift** between what was discussed and what landed in the spec.
- Any **subtle downstream implications** that only become obvious once drawn out.

Done when every discrepancy, assumption, and match is surfaced clearly.

### 4. Gate on confirmation

Ask the user:

> Does this visual match both your understanding and the spec, or does anything look off from what you pictured?

- If anything is off, clarify and update the spec, glossary/ADR, or visual, then re-verify.
- Clear the design for implementation (`/to-tickets`, `/implement`, or `/develop`) only when the user explicitly confirms that their understanding and the spec align.
