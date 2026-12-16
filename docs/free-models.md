# Free models and your own API

The chat (⌘J) can be answered by a model on your Mac, by a free tier of a hosted service, by Claude, or by an API of your own. This page says how to turn each on, what was measured, and what was not.

## Turning one on

1. `cp .env.example .env` (or Crucible → Settings → Помощник → «Открыть файл .env», which makes `~/Library/Application Support/Crucible/.env`).
2. Set `CRUCIBLE_PROVIDER` to the one you want and paste the key of that service after its `=`. The file is yours: `.gitignore` keeps `.env` out of the repository. A real environment variable of the same name wins over the file, and a choice made in the app's Settings wins over `CRUCIBLE_PROVIDER`.
3. `crucible services` says which services have a key; `crucible models <service>` lists what the service offers now (for OpenRouter only the free models that take tools); `scripts/free-models-gate` runs the chat's gate commands on everything that is within reach.

| Service (`CRUCIBLE_PROVIDER`) | Key | Where the key is made | What is free, as the service says (not measured here) | Tools offered |
|---|---|---|---|---|
| `ollama` | none | [ollama.com/download](https://ollama.com/download), then `ollama pull llama3.2:3b` | a model on your Mac | core |
| `openrouter` | `OPENROUTER_API_KEY` | openrouter.ai/keys | models priced 0 (suffix `:free`) with per-minute and per-day request limits; `openrouter/free` picks one | core |
| `gemini` | `GEMINI_API_KEY` | aistudio.google.com/apikey | the free tier of Google AI Studio | all |
| `groq` | `GROQ_API_KEY` | console.groq.com/keys | a free tier with per-minute token limits | core |
| `mistral` | `MISTRAL_API_KEY` | console.mistral.ai/api-keys | the Experiment plan | all |
| `cerebras` | `CEREBRAS_API_KEY` | cloud.cerebras.ai | a free tier with daily token limits | core |
| `github` | `GITHUB_TOKEN` (permission `models:read`) | github.com/settings/personal-access-tokens | free for experiments, with request limits | core |
| `nvidia` | `NVIDIA_API_KEY` | build.nvidia.com | developer credits, which a request of 34 000 tokens spends fast | core |
| `sambanova` | `SAMBANOVA_API_KEY` | cloud.sambanova.ai | a free tier with per-minute request limits | core |
| `huggingface` | `HF_TOKEN` | huggingface.co/settings/tokens | small monthly credits | core |
| `custom` | `CRUCIBLE_OPENAI_API_KEY` (if it needs one) | your own | LM Studio, vLLM, a company gateway: any OpenAI-compatible API, with `CRUCIBLE_OPENAI_BASE_URL` and `CRUCIBLE_OPENAI_MODEL` | all |
| `claude`, `hybrid` | `ANTHROPIC_API_KEY` | console.anthropic.com | paid | all |

The addresses, default models and limits of the hosted services above are from memory of their documentation and from the public model lists (OpenRouter, NVIDIA, SambaNova and Hugging Face answered `GET /models` without a key on 16.12.2026; Groq, Mistral and Cerebras answered 401 or 403, so the address exists; Gemini's list answered 404 without a key and GitHub Models' list answered with an empty body). **None of the hosted free tiers could be called here: each needs a key made in the name of its user.** The provider that talks to all of them (`OpenAICompatibleProvider`) is tested against a stand-in service for the protocol (streaming, tool calls in pieces, a service that numbers every call 0, thinking between `<think>` tags, rate limits and a retry, errors in a list as Gemini sends them, a model that wants `max_completion_tokens`) and against a real server that speaks it (Ollama's `/v1`). If a service answers differently on your key, `scripts/free-models-gate` and the error the chat shows are the first things to read.

## Which tools a model is offered

The assistant has up to 56 tools. Offered all of them a request is about 34 000 tokens (counted from characters, not with a tokenizer), which a small window or a free tier cannot take. `CRUCIBLE_TOOLS` picks:

| | tools | about | for |
|---|---|---|---|
| `all` | up to 56 | 34 000 tokens | Claude, Gemini, Mistral, your own API |
| `core` | 24: find, set, add, replace, build, edit, scene, section, run, compare, estimate, optimize… | 4 500 tokens | Ollama and the free tiers with small limits |
| `mini` | 9: find, get, set, add, build, edit, scene, explain, undo | 1 500 tokens | a window of 8 000 characters or less |

With `core` or `mini` the chat has no engine, rocket, chemistry, CAD and other calculators: a request for them is answered in words. The gate skips the cases a profile cannot do instead of failing them.

## What was measured

Measured on 16.12.2026 on the author's Mac with Ollama: the **core** tools, the chat's gate commands (`Validation/assistant/commands.json`, 90 of them), temperature 0, at most 8 rounds a command. A command passes when the project it leaves is the one asked for (the gate judges only the result). 64 of the 90 can be done with the core tools: 31 in the tune half and 33 in the hidden half; the other 26 need the engine, rocket, chemistry and other calculators and were skipped, not failed.

| Model | Size | Through | tune (31) | hidden (33) |
|---|---|---|---|---|
| `llama3.2:3b` | 2.0 GB | `OllamaProvider` (Ollama's own API) | 10 (32 %) | 12 (36 %) |
| `llama3.2:3b` | | `OpenAICompatibleProvider` over Ollama's `/v1` | 10 (32 %) | 12 (36 %) |
| `qwen2.5:3b` | 1.9 GB | `OllamaProvider` | 13 (42 %) | 12 (36 %) |
| `qwen2.5:3b` | | `OpenAICompatibleProvider` over `/v1` | 14 (45 %) | 12 (36 %) |
| `qwen3:4b` | 2.5 GB | `OllamaProvider` | 10 (32 %) | 4 (12 %) |
| `qwen2.5-coder:7b` | 4.7 GB | `OllamaProvider` | 4 (13 %), no tool call made in any of the 31 | not run |
- The two providers agree: the same cases pass through the new one as through the old one (the totals differ by one case for `qwen2.5:3b`), so the new provider is a faithful carrier of the protocol; the models are what limits the score.
- These are models of 2 to 4 billion parameters. They manage a plain edit of one number and fail at what needs care: a value in other units (km/h, degrees), the right kind for a new part, a formula, the parent of a new part, a run. The S3 gate asks 90 % of the hidden half; no small free model is near it, and the first thing to try with a key is a large hosted free model (`openrouter` with `CRUCIBLE_MODEL=openrouter/free` or a 70B+ one from `crucible models openrouter`, `groq`, `gemini`).
- On 05.11.2026 Haiku 5.5 did 97 % of the hidden half (paid, with the 18 tools of that day): not comparable with these rows, which have another tool set.
- None of the hosted services was measured: each needs a key made in the name of its user. With the key in `.env`, `scripts/free-models-gate` measures it the same way and prints the same table lines.


## What was tried and dropped

- **Pollinations** (a keyless hosted model, `text.pollinations.ai/openai`): a chat without tools answered; with `stream: true`, which the chat uses, every request was refused with 400 `Invalid model or alias`, and a request without streaming was refused after the first with `Free limit reached: 1 reply every 45 seconds per network`. Not usable for a chat that makes several calls to answer once, so it is not in the list (16.12.2026).
- **`qwen2.5-coder:7b` under Ollama** is marked as taking tools, but writes its call as JSON text in the answer: through `/v1` the text came back as words, and in the gate through Ollama's own API it made no call in any of the 31 commands (the 4 that passed are commands that ask for nothing to change). Use `qwen2.5`, `llama3.x` or `qwen3`.
