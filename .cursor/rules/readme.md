# Maintaining the repository rules

Start normal work at [AGENTS.md](../../AGENTS.md). The [rules index](rules_index.mdc)
owns selection. The [implementation index](../../docs/implemente/readme.md)
maps tasks to code, evidence and procedures. The [repository skill](../../.codex/skills/plug-agente-repo-rules/SKILL.md)
routes to both.

## Loading model

- **Global** — only `rules_index.mdc` and `general_rules.mdc`
  use `alwaysApply: true`. Keep them short and omit
  globs. Limit them to common decisions and routing.
- **Matched by path** — project specifics, Dart style, Flutter components, desktop design and
  testing use `alwaysApply: false` with relevant file patterns. For example,
  a shared utility should not trigger both widget and desktop design guides.
- **Selected by task** — architecture, null safety and SOLID use descriptions
  without broad `lib/**` globs. Apply them when their subject is involved.
  Automatic matches never override an explicit requirement in the index,
  including project specifics for code and tests and test evidence for reviews and fixes.
- **Reference material** — [Dart features](reference/dart_features.md)
  extend the Dart style rule for the syntax in use. The
  [examples](reference/examples.md) are optional. Keep code samples out of
  automatically matched rules.
- **Local details** — the [project table](project_specifics.mdc#required-by-topic)
  owns selection of [scoped Markdown sections](plug/). These files are part
  of the project rule. Open only the relevant sections. Keep procedures,
  implementation details and dated decisions in the owning guide under `docs/`.

## Changing the index

1. Place a reusable requirement in its thematic owner. Keep local decisions
   in the project rule or its linked topic. When ownership changes update
   the relevant routing table and incoming links together.
2. For a feature change, follow the [handoff guidance](../../docs/implemente/readme.md#continuing-work).
   Keep the task key searchable, paths relative and section anchors stable.
3. Verify the frontmatter, links and [catalog coverage](../../docs/implemente/readme.md#check-coverage-after-a-change).
   Try the lookup for one related and one unrelated task.
   Check that common instructions remain reachable and
   unrelated procedures stay out of the initial reading.

## Reuse in another repository

Copy the universal collaboration, architecture, design and test rules with
the index. Include Dart and Flutter rules only for matching stacks.
Adapt the layer boundaries, project rule, topic links, stack, error
contracts, runtime, integration requirements and entry points. Recheck globs
against the destination tree and remove links to unrelated Plug procedures.
