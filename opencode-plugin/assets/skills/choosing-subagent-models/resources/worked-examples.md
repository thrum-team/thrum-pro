# Worked Examples — Claude `Agent()` and Workflow `agent()`

Before using these snippets, resolve the literal `model` (and `effort`, where
exposed) for your runtime and role with:

```bash
thrum config list-role-models --runtime <runtime> --role <role>
```

## Claude `Agent()` tool

**Below is ONE example of a `judgment`-tier spawn through Claude's own Agent
tool (which takes no `effort` argument).** It is Claude-specific syntax; the
`model` value comes from `thrum config list-role-models`. Under a different
runtime, use that runtime's own spawn mechanism and its own resolved
model+effort.

```python
Agent(subagent_type="general-purpose", model="<from thrum config list-role-models>",
      description="Code-quality review of <branch>",
      prompt="...")
```

## Workflow `agent()`

**Workflow `agent()` — effort IS a literal argument. Pass it, resolved for
your runtime's tier:**

```javascript
agent(prompt, { model, effort })   // `model`/`effort` = your runtime's resolution
                                    // of the `judgment` tier (reviewer/implementer)
                                    // or the `mechanical` tier (sub-agent) —
                                    // run `thrum config list-role-models`
                                    // for the literal values
```
