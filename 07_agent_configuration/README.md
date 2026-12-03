# Agent configuration

CASSIE ran on ElevenLabs Agents. The five study configurations are five branches of a single agent that differ only in system prompt and in the PubMed tools (MCP) or knowledge base (RAG) attached. Everything else is identical across branches.

- `agent_configuration.json`: settings shared by all branches (LLM, temperature, speech-to-text, text-to-speech, voice, turn-taking), the per-branch differences, the PubMed MCP server and its five tools, and the RAG retrieval settings.
- `system_prompt_no_scaffold.md`, `system_prompt_basic.md`, `system_prompt_advanced.md`: the system prompts exactly as saved in the agent (Appendices B, C and D of the paper). The Advanced prompt is shared by the Advanced, MCP and RAG configurations.

Settings were read from the agent editor on 25 November 2026. Credentials, account identifiers and the MCP server address are not included.
