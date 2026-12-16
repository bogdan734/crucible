extension DotEnv {
    /// The text of `.env.example`, the file a person starts from; a test holds the two equal.
    static let template = #"""
# Crucible: the settings of one user.
#
# Copy this file to `.env` in the folder you run `crucible` from, or to
# ~/Library/Application Support/Crucible/.env, which the app finds wherever it starts
# (Settings > Помощник > "Открыть .env" makes that file for you). Fill in only what you use.
#
# `.env` is yours: it is in .gitignore and is never committed. A real environment
# variable of the same name wins over this file, and a choice made in the app's
# Settings wins over CRUCIBLE_PROVIDER.

# Who answers in the chat. One of:
#   ollama       a model on this Mac, free, no key
#   claude       Anthropic, paid
#   hybrid       Claude Haiku with Opus where it is needed, paid
#   local      a Local node on this Mac
#   custom       your own OpenAI-compatible API (the three CRUCIBLE_OPENAI_ lines below)
#   openrouter, gemini, groq, mistral, cerebras, github, nvidia, sambanova, huggingface
#                free tiers: make a key (address above each key) and paste it after the =
# Left empty: Claude if ANTHROPIC_API_KEY is set, else the first free service below
# whose key is set, else Claude (which then asks for its key).
CRUCIBLE_PROVIDER=

# The model, when it is not the provider's default. `crucible models <service>` lists
# what a service offers; for OpenRouter only the free ones that take tools.
CRUCIBLE_MODEL=

# How many tools the model is offered: `all`; `core` (24 tools, about 4 500 tokens in a
# request: for a small window or a free tier); or `mini` (9 tools, about 1 500 tokens:
# find, set, add, build, edit, look). Empty: what suits the provider.
CRUCIBLE_TOOLS=

# --- On this Mac: free, no key ---
OLLAMA_HOST=http://127.0.0.1:11434
OLLAMA_MODEL=

# --- Free tiers ---
# https://openrouter.ai/keys
OPENROUTER_API_KEY=
# https://aistudio.google.com/apikey
GEMINI_API_KEY=
# https://console.groq.com/keys
GROQ_API_KEY=
# https://console.mistral.ai/api-keys
MISTRAL_API_KEY=
# https://cloud.cerebras.ai
CEREBRAS_API_KEY=
# A GitHub token with the models:read permission: https://github.com/settings/personal-access-tokens
GITHUB_TOKEN=
# https://build.nvidia.com
NVIDIA_API_KEY=
# https://cloud.sambanova.ai
SAMBANOVA_API_KEY=
# https://huggingface.co/settings/tokens
HF_TOKEN=

# --- Paid ---
# https://console.anthropic.com/settings/keys
ANTHROPIC_API_KEY=

# --- Your own API: anything that speaks the OpenAI chat-completions protocol ---
# (LM Studio: http://127.0.0.1:1234/v1, vLLM, a company gateway)
CRUCIBLE_OPENAI_BASE_URL=
CRUCIBLE_OPENAI_API_KEY=
CRUCIBLE_OPENAI_MODEL=

# --- Local ---
LOCAL_ADDRESS=

"""#
}
