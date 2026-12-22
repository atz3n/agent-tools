# LLM Proxy

A lightweight reverse proxy for LLM inference providers: **one host:port** for all of them, each provider's credentials injected internally, a per-route endpoint whitelist, and an optional model allowlist. Agents never see any API key.

The wire format is **never translated** — each route passes its provider's native dialect through untouched and SSE streams are byte-copied unbuffered. The proxy is a credential broker and policy gate; model selection stays in the agent (e.g. pi's `/model`).

## Quick start

```bash
echo "sk-or-v1-your-key-here" > secrets/openrouter-api-key.txt   # optional — only /openrouter needs it
echo "some-random-token" > secrets/llm-proxy-token.txt           # optional gate, see Security posture

./scripts/build-docker.sh && ./scripts/run-docker.sh

curl -s http://localhost:8089/mlx-serve/health
curl -s http://localhost:8089/openrouter/v1/models
```

Host face `http://localhost:8089`; a container dials `http://llm-proxy:8089` on the shared `pia-network` (`pia init` creates it; `run-docker.sh` only asserts it) — that name is what the pia image bakes as its inference route. The compose `container_name` **is** the address: renaming it breaks every agent that resolves it.

## Routes

Every route sits under a uniform `/<provider>/v1/...` prefix, which is stripped before forwarding; where the upstream's own path differs (OpenRouter uses `/api/v1`) a path alias restores it — the only rewriting the proxy does. The upstream-native form (`/openrouter/api/v1/...`) is accepted too.

| Route | Public path | Method | Upstream path | Upstream | Description |
|-------|-------------|--------|---------------|----------|-------------|
| `/openrouter` | `/v1/chat/completions` | POST | `/api/v1/chat/completions` | `https://openrouter.ai` | Chat completions (streaming + non-streaming). Injects the OpenRouter key as a Bearer token. |
| `/openrouter` | `/v1/messages` | POST | `/api/v1/messages` | | Anthropic-Messages dialect — pi's built-in openrouter provider uses it; from a `/v1` base its SDK sends `/v1/v1/messages`, which the alias collapses. `?beta=true` allowed. |
| `/openrouter` | `/v1/models` | GET | `/api/v1/models` | | Model catalog |
| `/openrouter` | `/v1/models/count`, `/v1/models/user` | GET | `/api/v1/models/count`, `/api/v1/models/user` | | Model count / user models |
| `/openrouter` | `/v1/model/{author}/{slug}` | GET | `/api/v1/model/{author}/{slug}` | | Model details (singular `model`, per spec) |
| `/openrouter` | `/v1/models/{author}/{slug}/endpoints` | GET | `/api/v1/models/{author}/{slug}/endpoints` | | Model endpoint metadata |
| `/openrouter` | `/v1/providers` | GET | `/api/v1/providers` | | Provider metadata |
| `/mlx-serve` | `/v1/chat/completions` | POST | *(same)* | `http://host.docker.internal:11234` (env `MLX_SERVE_URL`) | OpenAI-compatible completions on the local model server. Client auth is stripped. |
| `/mlx-serve` | `/v1/messages` | POST | *(same)* | | Anthropic dialect — streaming, tool calling, extended thinking. |
| `/mlx-serve` | `/v1/models` | GET | *(same)* | | Model catalog (loaded models + capabilities) |
| `/mlx-serve` | `/health` | GET | *(same)* | | Health check |

Unknown prefixes and non-whitelisted paths return **404**; a whitelisted path reached with the wrong method (HEAD included) returns **405**; OPTIONS and TRACE are not implemented and return **501** from the HTTP layer itself. The `/openrouter` route is disabled (404) while `OPENROUTER_API_KEY` is unset.

The whitelists cover inference and the read-only catalog and nothing else. OpenRouter's account surfaces (`/key`, `/generation`, `/credits`, `/guardrails`, …) stay unlisted because, reached through the injected credential, they would hand key identity, spend limits and request history to any caller — query openrouter.ai directly with the real key for account info. mlx-serve's model-lifecycle routes (`/v1/load-model`, `/v1/unload-model`, `/v1/models/rescan`) stay unlisted because an agent could unload the model pi is running on.

## Configuration

| Variable | Default | Purpose |
|----------|---------|---------|
| `PORT` | `8089` | Listen port |
| `BIND_HOST` | `0.0.0.0` | Inside Docker `0.0.0.0` is required and compose publishes `127.0.0.1` only; set `127.0.0.1` when running directly on a host |
| `OPENROUTER_API_KEY` | — | Injected into `/openrouter` requests; empty disables the route |
| `MLX_SERVE_URL` | `http://host.docker.internal:11234` | mlx-serve route target |
| `LLM_PROXY_TOKEN` | — | Optional client gate (see Security posture) |
| `ALLOWED_MODELS` | _(any)_ | Comma-separated model allowlist for completion bodies — both `/chat/completions` and `/messages` dialects, all routes. Strict: with a non-empty list, a body without a parsable `model` is rejected **400** |
| `LLM_UPSTREAM_TIMEOUT` | `600` | Upstream read timeout (seconds) — long, for reasoning models |

## Security posture — open by default (deliberate)

With `LLM_PROXY_TOKEN` unset the proxy authenticates **no one**: anything that can reach the port may spend through the injected credentials. That is a conscious default for a single-user host whose only consumers are agents you control, and it holds because of *reach*, not authentication — compose publishes `127.0.0.1:8089` only, everything local can connect (any host process, and every container on the shared `pia-network`, which is where the agents live), and browsers largely cannot ride it (JSON `POST`s trigger a CORS preflight the proxy never answers; form-encoded fallbacks are rejected upstream).

What an open port cannot bound is a *misbehaving or compromised agent* burning credits — that bound belongs at the provider, so **use a dedicated OpenRouter key with a small per-key spend limit**. Set `LLM_PROXY_TOKEN` the moment the box is shared, long-running, or reachable beyond localhost, and give the client the same value: `LLM_PROXY_TOKEN` on the pia container, or `"apiKey": "<token>"` in a plain `models.json`.

## Clients

The [pia harness](../../harnesses/pia/README.md#inference) wires pi with a single provider extension and **no `models.json`**: an `openrouter` `baseUrl` override of pi's built-in provider (its catalog, thinking levels and dialect handling preserved) plus a dynamically discovered `mlx-serve` provider, configured by `LLM_PROXY_URL` and the optional `LLM_PROXY_TOKEN`.

Without the extension, plain `models.json` works — one host, dummy keys, and the client keeps its own model picker (`llm-proxy` is the name a container resolves; a host-side config uses `localhost`). A custom provider's `models` must be declared explicitly, since nothing discovers them:

```json
{
  "providers": {
    "openrouter": { "baseUrl": "http://llm-proxy:8089/openrouter/v1", "apiKey": "none" },
    "mlx-serve": {
      "baseUrl": "http://llm-proxy:8089/mlx-serve/v1",
      "api": "openai-completions",
      "apiKey": "none",
      "models": [ ... ]
    }
  }
}
```

An `openrouter` entry like that one is a built-in **override**, not a custom provider: only the endpoint changes, and it ends in `/openrouter/v1` because pi speaks two dialects through that one base — the OpenAI implementation appends `/chat/completions`, the Anthropic SDK appends `/v1/messages` — and the route's alias normalizes both. With `LLM_PROXY_TOKEN` set, use `"apiKey": "<token>"`: pi sends it as a Bearer header, the proxy validates it and swaps in the real credential.

## Logging

Every request logs to stderr in the repo's proxy format, enriched with the model and (non-streaming only) token usage:

```
[proxy] 2026-07-27T13:48:54Z POST /openrouter/v1/chat/completions 200 from 127.0.0.1 tokens=10+2 model=openai/gpt-4o
[proxy] 2026-07-27T13:49:00Z POST /mlx-serve/v1/chat/completions 200 from 127.0.0.1 stream model=qwen/qwen3.6-35b-a3b
```

## Testing

```bash
python3 -m unittest tests.test_server -v    # or ./scripts/test-project.sh
```

The suite pins both route whitelists, credential injection and the disabled-route behaviour, the token gate, the model allowlist, path aliasing, method-face semantics and streaming pass-through. Test names are the list.

## Spec

- `specs/proxy/openapi.yml` — this proxy's own OpenAPI document: every public route, the optional `LLM_PROXY_TOKEN` gate, the model allowlist responses and the pass-through/SSE contract.
- `specs/openrouter/openapi.yaml` — the upstream OpenAPI document (server root `https://openrouter.ai/api/v1`).
- `specs/mlx-serve/api.md` — the HTTP API reference from the [ddalcu/mlx-serve](https://github.com/ddalcu/mlx-serve) repo (`docs/api.md`, fetched from commit `9e3311c21743`); the project ships no OpenAPI file.

Both route whitelists are aligned against these documents.
