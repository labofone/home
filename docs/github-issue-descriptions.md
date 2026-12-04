# Writing GitHub Issues

Issues describe *what needs to be done*. Decisions, risks, and results belong in PR bodies or ADRs.

---

## Issue body (three sections)

### `## Problem`

Current state, consequence, scope. Include a mapping table if transforming labels/fields.

```markdown
## Problem

The repository encodes X as Y, causing: consequence 1, consequence 2.

### Mapping

| Old | New | Notes |
|---|---|---|
| `priority:p1` label | `priority: high` mirror of the GitHub Priority field | No label created |
```

### `## Implementation plan`

Phases with concrete commands. Each phase self-contained.

```markdown
## Implementation plan

### Phase 1: verify
Check X exists: `command`.

### Phase 2: migrate
Collect: `gh list ...`
Transform: `gh edit N --flag value`
```

### `## Acceptance criteria`

Verifiable conditions agents gate closure on.

```markdown
- [ ] All N issues carry `area:X`, no old tag
- [ ] `gh label list | grep -c "old-tag"` returns 0
- [ ] No issue loses priority/ownership
```

---

## Frontmatter

The mirror frontmatter schema — `priority`, `area`, `type`, `depends_on`, `relates_to`, `agent` — and
its vocabulary live in one place, `docs/issue-structure.md`. Do not restate it here; that guide is the
single source the docs-maintainer follows. In short: split fields, no flat `labels` array, `priority` is
the lowercase mirror of the native Priority field, and `depends_on`/`relates_to` are issue-number arrays.

---

## Finding labels

Run `gh label list`. Pick one `area:*` and one `type:*` that describe the issue (vocabulary in
`docs/issue-structure.md`).

---

*Derived from #78, #83, #85. Updated 2026-12-03.*
