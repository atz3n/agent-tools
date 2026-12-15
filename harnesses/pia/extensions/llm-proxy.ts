import { createProvider, type Model, type RefreshModelsContext } from "@earendil-works/pi-ai";
import { openAICompletionsApi } from "@earendil-works/pi-ai/compat";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const PROVIDER_ID = "mlx-serve";
const BASE = process.env.LLM_PROXY_URL ?? "http://llm-proxy:8089";
const BASE_URL = `${BASE}/mlx-serve/v1`;
const CATALOG_URL = `${BASE_URL}/models`;

const PROXY_TOKEN = process.env.LLM_PROXY_TOKEN ?? "none";

const STARTUP_FETCH_TIMEOUT_MS = 5000;
const STARTUP_FETCH_ATTEMPTS = 2;

const DEFAULT_CONTEXT_WINDOW = 128_000;
const DEFAULT_MAX_TOKENS = 8_192;

interface MlxServeCatalogEntry {
	id: string;
	state?: string;
	capabilities?: string[];
	input_modalities?: string[];
	context_length?: number;
	agent_budget?: { context?: number; output?: number; compaction_reserve?: number };
}

function toChatModel(entry: MlxServeCatalogEntry): Model<"openai-completions"> | null {
	const capabilities = Array.isArray(entry.capabilities) ? entry.capabilities : [];
	if (!capabilities.includes("chat")) return null;

	const input = (Array.isArray(entry.input_modalities) ? entry.input_modalities : []).filter(
		(modality) => modality === "text" || modality === "image",
	);

	return {
		type: "chat",
		id: entry.id,
		name: entry.id.split("/").pop() ?? entry.id,
		api: "openai-completions",
		provider: PROVIDER_ID,
		baseUrl: BASE_URL,
		reasoning: capabilities.includes("reasoning"),
		input: input.length > 0 ? (input as ("text" | "image")[]) : ["text"],
		cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
		contextWindow: entry.context_length && entry.context_length > 0 ? entry.context_length : DEFAULT_CONTEXT_WINDOW,
		maxTokens: entry.agent_budget?.output && entry.agent_budget.output > 0 ? entry.agent_budget.output : DEFAULT_MAX_TOKENS,
	};
}

async function fetchCatalog(signal: AbortSignal): Promise<Model<"openai-completions">[]> {
	const response = await fetch(CATALOG_URL, { signal, headers: { Authorization: `Bearer ${PROXY_TOKEN}` } });
	if (!response.ok) throw new Error(`mlx-serve catalog: HTTP ${response.status}`);
	const body = (await response.json()) as { data?: MlxServeCatalogEntry[] };
	const models: Model<"openai-completions">[] = [];
	for (const entry of body.data ?? []) {
		const model = toChatModel(entry);
		if (model) models.push(model);
	}
	const ready = (id: string): number => {
		const entry = (body.data ?? []).find((candidate) => candidate.id === id);
		return entry?.state === "ready" ? 0 : 1;
	};
	return models.sort((a, b) => ready(a.id) - ready(b.id) || a.id.localeCompare(b.id));
}

function describeError(error: unknown): string {
	if (!(error instanceof Error)) return String(error);
	const cause = error.cause instanceof Error ? error.cause.message : "";
	return cause ? `${error.name}: ${error.message} (${cause})` : `${error.name}: ${error.message}`;
}

const UNRESOLVED_HOST = /ENOTFOUND|EAI_AGAIN|getaddrinfo/;

export default async function (pi: ExtensionAPI): Promise<void> {
	pi.registerProvider("openrouter", {
		baseUrl: `${BASE}/openrouter/v1`,
		apiKey: PROXY_TOKEN,
	});

	let baseline: Model<"openai-completions">[] = [];
	for (let attempt = 1; attempt <= STARTUP_FETCH_ATTEMPTS; attempt++) {
		try {
			baseline = await fetchCatalog(AbortSignal.timeout(STARTUP_FETCH_TIMEOUT_MS));
			break;
		} catch (error) {
			const message = describeError(error);
			console.error(`[llm-proxy] baseline catalog fetch failed (attempt ${attempt}/${STARTUP_FETCH_ATTEMPTS}): ${message}`);
			if (attempt === STARTUP_FETCH_ATTEMPTS && UNRESOLVED_HOST.test(message)) {
				const host = new URL(BASE).hostname;
				console.error(`[llm-proxy] '${host}' does not resolve: this container is not on the network the services are on.`);
				console.error(`[llm-proxy] On the host: 'pia doctor' reports the network and its fix.`);
			}
		}
	}

	pi.registerProvider(
		createProvider<"openai-completions">({
			id: PROVIDER_ID,
			name: "MLX Serve (llm-proxy)",
			baseUrl: BASE_URL,
			auth: {
				apiKey: {
					name: "llm-proxy token",
					resolve: async () => ({ auth: { apiKey: PROXY_TOKEN } }),
				},
			},
			models: baseline,
			api: openAICompletionsApi(),
			fetchModels: (context: RefreshModelsContext) => fetchCatalog(context.signal),
		}),
	);
}
