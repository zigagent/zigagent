# Agent Launching Capability

Your ZigAgent now supports **launching specialized subagents** to handle targeted tasks! This allows your main agent to delegate work to other agents optimized for specific domains.

## Quick Start

### Usage Pattern

```bash
# Command format
./zig-out/bin/zigagent -a launcher "launch a [agent-type] agent to [do something]"
```

### Example Commands

```bash
# Research a topic
./zig-out/bin/zigagent -a launcher "launch a researcher agent to find information about dolphins"

# Analyze code
./zig-out/bin/zigagent -a launcher "launch an explorer agent to analyze the authentication module"

# Run tests
./zig-out/bin/zigagent -a launcher "launch a task agent to run the test suite"

# Complex work
./zig-out/bin/zigagent -a launcher "launch a general agent to refactor the API endpoints"
```

## How It Works

1. **User Request** → Asks for agent launch
2. **Launcher Agent** → Detects the request using system prompt
3. **Tool Invocation** → Calls `launch_agent` tool with context
4. **Subagent Spawn** → New zigagent instance launches
5. **Task Execution** → Subagent completes specialized work
6. **Result Return** → Output captured and returned to user

## Supported Agent Types

### `explorer` (Fast Research)
- Fast codebase exploration and research
- Uses: grep, file listing, pattern search
- Great for: "Find where X is implemented", "Understand module Y"
- Example: `"Launch explorer to find all authentication handlers"`

### `task` (Command Execution)
- Runs commands with concise output
- Returns brief success/failure status
- Great for: Tests, builds, lints, CI/CD tasks
- Example: `"Launch task agent to run CI tests"`

### `researcher` (Deep Research)
- Thorough research and information synthesis
- Cross-references sources and cites facts
- Great for: Topic research, domain learning
- Example: `"Launch researcher to learn about machine learning"`

### `general` (Full Capability)
- Complete multi-step complex work
- All tools available
- Great for: Large refactors, architectural changes
- Example: `"Launch general agent to modernize the codebase"`

## Implementation Details

### New Tool: `launch_agent`

**Parameters:**
- `agent_type` (string): Type of subagent to launch
- `task_name` (string): Short descriptive name
- `prompt` (string): Detailed task with full context

**Handler Features:**
- Safely escapes prompt for shell execution
- Runs `zigagent --task "..."` in subprocess
- Captures all output
- Returns formatted results with exit code

### Launcher Agent Configuration

File: `agents/launcher/agent.json`

```json
{
    "name": "launcher",
    "description": "Agent launcher - spawns subagents for specialized tasks",
    "system_prompt": "You are an agent launcher. When asked to launch an agent, use the launch_agent tool with clear context and detailed prompts.",
    "tools": ["launch_agent", "think", "finish"]
}
```

The launcher agent is specialized to:
- Recognize launch requests naturally
- Provide comprehensive context to subagents
- Process and return subagent results

## Code Changes

### `src/tools.zig`

1. **Added tool definition** (lines ~108-121):
   - Name: `launch_agent`
   - Description: Clear purpose statement
   - 3 parameters with full docs
   - Handler: `&handleLaunchAgent`

2. **Added handler function** (lines ~339-...):
   - Escapes quotes, backslashes, newlines in prompt
   - Builds command: `zigagent --task "{escaped_prompt}"`
   - Executes via `popen()` for subprocess handling
   - Captures all output
   - Returns formatted results with exit code

### `agents/launcher/agent.json`

- Created new launcher agent configuration
- Optimized system prompt for delegation
- Restricted tools to launcher-specific set
- Clear instructions for providing context

## Best Practices

### ✅ DO

- Provide complete context in the prompt
- Include file paths, search terms, or specific requirements
- Give the subagent everything it needs to succeed independently
- Use appropriate agent type for the task
- Match agent capability to complexity level

### ❌ DON'T

- Assume subagent has context from previous messages
- Launch multiple agents simultaneously (use sequentially)
- Give vague or incomplete prompts
- Use general agent for simple tasks (use explorer or task)
- Skip important details thinking subagent will ask

## Example Workflows

### Research Workflow
```
User: "I need information about Zig programming language"
  ↓
Launcher Agent: Detects research request
  ↓
Tool Call: launch_agent(
  agent_type="researcher",
  task_name="zig-research",
  prompt="Research Zig programming language: history, key features, performance characteristics, use cases, community..."
)
  ↓
Researcher Subagent: Gathers comprehensive information
  ↓
Result: Returns findings to user
```

### Code Analysis Workflow
```
User: "Analyze our authentication system design"
  ↓
Launcher Agent: Detects analysis request
  ↓
Tool Call: launch_agent(
  agent_type="explorer",
  task_name="auth-analysis",
  prompt="Explore and analyze our authentication system. Find all auth-related files, understand the architecture, identify key functions and security patterns..."
)
  ↓
Explorer Subagent: Maps authentication code
  ↓
Result: Returns architecture analysis
```

## Testing

### Verify Tool Registration
```bash
# Launch interactive mode and check tools
./zig-out/bin/zigagent -i
# Then type: /tools
# Should see "launch_agent" in the list
```

### Verify Launcher Agent
```bash
# Check agent exists
ls -la agents/launcher/

# Try a simple request (may require API key)
export OPENROUTER_API_KEY="your-key-here"
./zig-out/bin/zigagent -a launcher "launch a task agent to echo hello"
```

## Future Enhancements

- [ ] Agent output streaming instead of buffering
- [ ] Parallel agent launching
- [ ] Agent communication/result passing
- [ ] Custom agent definitions
- [ ] Agent resource limits
- [ ] Result caching

## Troubleshooting

### Subagent not launching?
- Verify `zigagent` binary is in PATH
- Check API key configuration
- Review prompt for special characters

### Poor subagent results?
- Provide more context in the prompt
- Include specific file paths or patterns
- Break complex tasks into smaller steps

### Command escaping issues?
- Avoid complex shell metacharacters in prompts
- Use simple, clear language in task descriptions

---

## Interactive Mode - Agent Launching

You can now launch agents directly from interactive chat mode without needing the `-a launcher` flag!

### Usage in Interactive Mode

Simply type natural language requests to launch agents:

```
╰─ launch a researcher agent to find information about dolphins
```

Or any variation:
- `launch a task agent to run tests`
- `spawn an explorer to analyze the auth module`
- `invoke a general agent to refactor code`

### How It Works in Interactive Mode

1. You're in the default agent (no special launcher needed)
2. You ask to "launch" an agent
3. The agent recognizes the request from system prompt instructions
4. Calls the `launch_agent` tool automatically
5. Subagent executes
6. Results returned to you

### Example Interactive Session

```bash
$ ./zig-out/bin/zigagent -i

╔══════════════════════════════════════╗
║        ZigAgent v0.1.0              ║
║  Advanced CLI Agent System           ║
╚══════════════════════════════════════╝

╰─ launch a task agent to echo hello world

I will launch a task agent to execute the "echo hello world" command.

  → Tool call: launch_agent(agent_type: "task", task_name: "echo-hello-world", ...)

═══════════════════════════════════════════════════════════════
🤖 Agent 'echo-hello-world' (task) - Exit Code: 0
═══════════════════════════════════════════════════════════════
hello world
═══════════════════════════════════════════════════════════════

╰─ launch a researcher agent to find information about dolphins

I will launch a researcher agent to gather information about dolphins...
  → Tool call: launch_agent(agent_type: "researcher", ...)

[Results from researcher agent...]

╰─ exit
Goodbye!
```

### Key Differences: Interactive vs. Named Agent Mode

| Mode | Command | Best For |
|------|---------|----------|
| **Interactive Default** | `./zig-out/bin/zigagent -i` | Quick ad-hoc launching, exploratory work |
| **Launcher Agent** | `./zig-out/bin/zigagent -a launcher "..."` | Scripted launching, explicit delegation |

Both work the same way now - the agent recognizes the request and launches subagents automatically!

