# Quick Start - Agent Launching

## TL;DR

Start interactive mode and ask naturally:

```bash
$ ./zig-out/bin/zigagent -i

╰─ launch a researcher agent to find information about animals
```

Done! Agent will recognize the request and launch a subagent automatically.

## Usage Examples

```bash
# Research something
╰─ launch a researcher to learn about machine learning

# Analyze code  
╰─ spawn an explorer to analyze the auth module

# Run tasks
╰─ invoke a task agent to run the test suite

# Complex work
╰─ launch a general agent to refactor the codebase
```

## Trigger Words

Use any of these:
- **launch** (most common)
- **spawn**
- **invoke**
- **start**

## Agent Types

- **explorer** - Code research & analysis
- **task** - Run commands (tests, builds, etc)
- **researcher** - Deep topic research
- **general** - Complex multi-step work

## That's It!

All the magic happens automatically. The agent:
1. Recognizes your request
2. Calls the launch_agent tool
3. Spawns a subagent
4. Returns results in the chat

No special flags. No complex syntax. Just ask naturally!

---

For detailed info, see: `AGENT_LAUNCHING_README.md`
