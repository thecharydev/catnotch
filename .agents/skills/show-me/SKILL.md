---
name: show-me
description: Visually explain a feature, architecture, workflow, specification, existing implementation, or proposed design using diagrams, wireframes, and interactive visuals. Use when the user wants to understand how something works, visualize a plan, identify design gaps, or confirm shared understanding before development.
metadata:
  author: thecharydev
---

# Show Me

Turn complex ideas, technical systems, specifications and implementation plans into clear visual representations.

Help the user understand what exists, what is proposed, how it works and whether it matches their expectations.

## Core principles

- Show first, explain second.
- Prefer visuals over lengthy explanations.
- Choose the visual format based on the information.
- Keep visuals focused, readable and accurate.
- Preserve the project's terminology.
- Distinguish verified facts, proposed behavior and assumptions.
- Never invent missing functionality or decisions.
- Avoid unnecessary visual complexity.
- Operate in read-only mode unless explicitly instructed otherwise.

## 1. Understand the request

Determine what the user wants to visualize.

Supported scenarios include:

- Existing codebases
- Software architecture
- Proposed features
- Implementation plans
- Technical specifications
- User journeys
- Application workflows
- Data flow
- Database relationships
- API interactions
- UI layouts and interactions
- State transitions
- Infrastructure
- Dependencies
- Design alternatives
- Before-and-after comparisons

Adapt the review depth to the complexity of the request.

## 2. Gather context

Read relevant available sources:

- Current conversation
- User requirements
- Source code
- Specifications
- Architecture documents
- Design decisions
- Domain glossaries
- Database schemas
- API contracts
- Existing implementation plans

Only inspect sources relevant to the request.

When reviewing an existing implementation, verify behavior against
the source code.

When reviewing a proposed design, identify agreed requirements,
assumptions and unresolved decisions.

When comparing multiple sources, preserve their distinctions and
highlight contradictions.

If information is incomplete, visualize what is known and clearly
mark unknown areas.

## 3. Select the visual format

Choose the most effective representation for the subject.

| Subject | Preferred format |
|---|---|
| Architecture | Component diagram |
| Application workflow | Flowchart |
| API interactions | Sequence diagram |
| State lifecycle | State diagram |
| Database schema | ER diagram |
| Data movement | Data flow diagram |
| Infrastructure | Deployment diagram |
| Dependencies | Dependency graph |
| UI layout | Wireframe or HTML preview |
| User journey | Journey map |
| Execution order | Sequence diagram |
| Project timeline | Gantt chart |
| Design alternatives | Side-by-side comparison |
| Complex interactive systems | Interactive HTML/SVG |
| Before and after | Paired diagrams |

Prefer Mermaid when the environment supports it.

Use HTML, CSS, JavaScript or SVG when interaction, spatial
relationships or visual fidelity materially improve understanding.

Use text-based diagrams only when richer rendering is unavailable.

Do not force every topic into the same visual format.

## 4. Build the visual representation

Start with a high-level overview.

Progressively reveal details when necessary.

### End-to-end flow

Represent relevant:

- Entry points
- Triggers
- Processing steps
- Decision points
- Successful outcomes
- Failure paths
- Recovery mechanisms
- Edge cases
- Completion conditions

### Architecture and boundaries

Represent relevant:

- Components
- Responsibilities
- Module boundaries
- Communication paths
- External dependencies
- Data ownership
- Sources of truth
- Synchronous and asynchronous operations

### State and lifecycle

When the subject is stateful, represent:

- Initial state
- Valid transitions
- Transition triggers
- Intermediate states
- Error states
- Recovery transitions
- Terminal states

### UI and interactions

When a user interface is involved, represent:

- Layout
- Navigation
- Component placement
- User interactions
- Empty states
- Loading states
- Active states
- Error states
- Success states
- Transitions and animations
- Responsive behavior where relevant

### Data flow

When data movement is involved, represent:

- Data origin
- Transformation
- Validation
- Storage
- Retrieval
- Consumers
- Data boundaries

Include only sections relevant to the request.

## 5. Visual quality standards

- Keep labels short and meaningful.
- Maintain consistent naming.
- Use a consistent reading direction.
- Minimize crossing connections.
- Group related components.
- Clearly distinguish system boundaries.
- Label relationships where their meaning is unclear.
- Use color consistently and sparingly.
- Never rely exclusively on color to convey meaning.
- Avoid decorative elements that add no information.
- Split large diagrams into smaller focused diagrams.
- Avoid unnecessary implementation-level details.
- Maintain readable spacing and hierarchy.
- Verify diagram syntax before presenting.

Every visual should communicate a specific idea.

## 6. Interactive visualizations

When the environment supports interactive output and it improves
understanding, create a self-contained interactive visualization.

Useful interactions include:

- Expandable components
- Clickable nodes
- Step-by-step execution
- Flow highlighting
- State switching
- Scenario selection
- Before-and-after toggles
- Hover explanations
- Zoom and pan
- Success and failure simulations

Keep interactive visuals lightweight and functional.

Prefer self-contained HTML, CSS, JavaScript and SVG.

Avoid unnecessary frameworks and external dependencies.

Use simulated data when demonstrating proposed behavior.
Clearly label simulations.

Do not modify application code to create a visualization.

## 7. Compare understanding against reality

When multiple sources of intent, specification or implementation
exist, compare them after presenting the visuals.

Use a concise table.

| Area | Intended behavior | Documented or actual behavior | Status |
|---|---|---|---|
| Core behavior | ... | ... | ... |
| Scope | ... | ... | ... |
| Architecture | ... | ... | ... |
| Data boundaries | ... | ... | ... |
| Edge cases | ... | ... | ... |
| Failure handling | ... | ... | ... |
| UI behavior | ... | ... | ... |

Use consistent status labels:

- Match
- Partial match
- Gap
- Contradiction
- Assumption
- Unknown

Explicitly identify:

- Missing requirements
- Undocumented decisions
- Incorrect assumptions
- Contradictory behavior
- Unexpected dependencies
- Unhandled edge cases
- Downstream implications
- Differences between documented and actual behavior

Include evidence references where available.

Skip this section when there is no meaningful comparison to make.

## 8. Confirm shared understanding

When reviewing a proposed design before implementation, finish by
asking:

"Does this match what you had in mind, or is anything different
from what you pictured?"

If the user identifies a mismatch:

1. Identify the misunderstood requirement.
2. Revise the affected visual.
3. Recheck dependent flows and decisions.
4. Present the updated representation.
5. Request confirmation again.

Do not treat silence as confirmation.

Do not begin implementation or create implementation tickets
unless explicitly authorized.

For purely explanatory requests, deliver the visualization without
requiring confirmation.

## Output structure

Adapt the output to the request.

Preferred order:

1. Visual overview
2. Detailed visualizations
3. Brief explanation
4. Comparison, when applicable
5. Gaps and assumptions, when applicable
6. Confirmation, when applicable

For simple requests, a single diagram and a short explanation
may be sufficient.

For complex systems, provide multiple focused visuals with a
clear hierarchy.

## Verification

Before delivering, verify that:

- The visualization accurately represents available evidence.
- Important flows and relationships are included.
- Relevant failure paths are represented.
- Component responsibilities are clear.
- Terminology is consistent.
- Assumptions are explicitly marked.
- Diagrams are syntactically valid.
- Interactive elements work where testing is available.
- Proposed behavior is distinguishable from existing behavior.
- No application code was modified.
- No unrelated work was performed.

## Restrictions

- Do not implement features.
- Do not modify application source code.
- Do not create implementation tickets.
- Do not silently change requirements.
- Do not invent architectural decisions.
- Do not depend on another skill.
- Do not assume a specific technology stack.
- Do not require a particular project structure.
- Do not generate unnecessary documentation.
- Do not overcomplicate simple explanations.
