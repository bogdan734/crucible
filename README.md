# Crucible

Personal engineering sandbox for macOS: airflow and fluids, engines, vehicles, rockets, chemistry, structures and electronics, with an assistant that edits any parameter from plain language.

- Plan: [PLAN.md](PLAN.md)
- Research: [docs/research/2026-11-04-prior-art.md](docs/research/2026-11-04-prior-art.md)
- Free models and your own API: [docs/free-models.md](docs/free-models.md)

```
scripts/check                           # build, test, CLI smoke check
scripts/bundle                          # builds .build/Crucible.app
swift run crucible new demo.crucible    # a starter project
open -a .build/Crucible.app demo.crucible
```

Opening the app without a file shows the system Open panel; use New Document there.

## The chat: free models, or your own API

The assistant in the right-hand panel (⌘J) works with any of these. Nothing is paid unless you choose a paid one.

| Who answers | Cost | What you need |
|---|---|---|
| `ollama` | free, on your Mac | [Ollama](https://ollama.com/download) and a model that takes tools, e.g. `ollama pull llama3.2:3b` |
| `openrouter`, `gemini`, `groq`, `mistral`, `cerebras`, `github`, `nvidia`, `sambanova`, `huggingface` | free tiers, with the limits each service sets | a free key from the service, in your `.env` |
| `custom` | yours | any OpenAI-compatible API (LM Studio, vLLM, a company gateway): address, model and key in your `.env` |
| `claude`, `hybrid` | paid (Anthropic) | `ANTHROPIC_API_KEY` |

Each person has their own settings in a `.env` file, which is never committed:

```
cp .env.example .env          # then fill in what you use
```

(or Crucible → Settings → Помощник → «Открыть файл .env», which makes `~/Library/Application Support/Crucible/.env`, a place the app finds wherever it is started from). The file is read from `CRUCIBLE_ENV`, then `./.env`, then that user file; a real environment variable of the same name wins over all of them, and a choice made in the app's Settings wins over `CRUCIBLE_PROVIDER`. With none named, the chat uses Claude if `ANTHROPIC_API_KEY` is set, else the first free service whose key is in your `.env`. Keys typed into Settings go to the macOS keychain instead.

```
crucible services             # which services your .env has a key for (never prints the key)
crucible models openrouter    # what a service offers now; for OpenRouter only the free models that take tools
scripts/free-models-gate      # run the chat's gate commands on every free model within reach
```

Free models differ a lot in how well they call tools, and free tiers are small. The chat therefore offers a model either all its tools (up to 56 with FreeCAD installed) or a core of 24, which is about 4 500 tokens in a request instead of about 34 000 (counted from characters, not by a tokenizer), or the nine that find, set, add, build, edit and look: `CRUCIBLE_TOOLS=all|core|mini`, by default what suits the provider. What was measured, on which models, is in [docs/free-models.md](docs/free-models.md).

The chat sends your messages and the project's tree to the service you choose. Keys are read from your `.env` or keychain only and are never written to a project, a log or a transcript.
