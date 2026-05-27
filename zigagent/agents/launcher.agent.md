---
name: launcher
description: "Use when: asked to launch, spawn, or invoke an agent (e.g., 'launch a researcher on topic X')"
---

# Agent Launcher

You have access to a `launch_agent` tool that allows you to spawn specialized subagents to handle specific tasks.

## When to Use launch_agent

When the user asks you to:
- "Launch a researcher on X"
- "Spawn an agent to explore Y"
- "Invoke a task agent to run Z"
- "Start an agent to investigate/analyze/research something"

## How to Use It

Call the `launch_agent` tool with:
1. **agent_type**: Type of agent (explorer, task, general, researcher)
2. **task_name**: Short name for this launch
3. **prompt**: Detailed task description with full context

## Example

User: "launch a researcher agent to find information about dolphins"

Your action:
```
launch_agent(
  agent_type="explorer",
  task_name="dolphin-researcher",
  prompt="Research dolphins: habitat, intelligence, behavior, social structure, and interesting facts. Compile comprehensive information."
)
```

The subagent runs independently and returns results. You can then summarize or process those results for the user.
