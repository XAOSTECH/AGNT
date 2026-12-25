import * as vscode from 'vscode';

const VENDOR = 'agnt-ollama';
const DEFAULT_ENDPOINT = 'http://host.containers.internal:11434';
const ENDPOINT_SUFFIXES = ['/v1/chat/completions', '/api/chat', '/api'];

function normalizeEndpoint(endpoint: string): string {
    let normalized = endpoint.trim().replace(/\/+$/, '');
    for (const suffix of ENDPOINT_SUFFIXES) {
        if (normalized.endsWith(suffix)) {
            normalized = normalized.slice(0, -suffix.length).replace(/\/+$/, '');
            break;
        }
    }
    return normalized;
}

// Extended model info carried through the provider calls.
interface AgntModel extends vscode.LanguageModelChatInformation {
    ollamaName: string;
    endpoint: string;
}

// Minimal Ollama API shapes.
interface OllamaTagsModel {
    name: string;
    details?: { parameter_size?: string };
    context_length?: number;
    max_input_tokens?: number;
}
interface OllamaTagsResponse { models: OllamaTagsModel[] }
interface OllamaChunk {
    message?: {
        content?: string;
        tool_calls?: Array<{
            id?: string;
            function: { name: string; arguments: Record<string, unknown> };
        }>;
    };
    done?: boolean;
}

function resolveEndpoint(cfg?: Record<string, unknown>): string {
    const cfgUrl = cfg?.url;
    if (typeof cfgUrl === 'string' && cfgUrl) return normalizeEndpoint(cfgUrl);
    const configured = vscode.workspace.getConfiguration('agnt.ollama').get<string>('endpoint', DEFAULT_ENDPOINT);
    return normalizeEndpoint(configured);
}

function endpointCandidates(endpoint: string): string[] {
    const candidates = [endpoint];
    if (endpoint.includes('host.containers.internal')) {
        candidates.push(endpoint.replace('host.containers.internal', 'host.docker.internal'));
    } else if (endpoint.includes('host.docker.internal')) {
        candidates.push(endpoint.replace('host.docker.internal', 'host.containers.internal'));
    }
    return [...new Set(candidates)];
}

function extractText(parts: unknown[]): string {
    return parts
        .filter((p): p is vscode.LanguageModelTextPart => p instanceof vscode.LanguageModelTextPart)
        .map(p => p.value)
        .join('');
}

// Convert VS Code chat messages to the Ollama /api/chat format.
function toOllamaMessages(messages: readonly vscode.LanguageModelChatRequestMessage[]): object[] {
    const result: object[] = [];
    for (const msg of messages) {
        const parts = Array.isArray(msg.content) ? msg.content : [msg.content as unknown];

        const toolCallParts = parts.filter(
            (p): p is vscode.LanguageModelToolCallPart => p instanceof vscode.LanguageModelToolCallPart
        );
        const toolResultParts = parts.filter(
            (p): p is vscode.LanguageModelToolResultPart => p instanceof vscode.LanguageModelToolResultPart
        );
        const text = extractText(parts);

        if (toolResultParts.length > 0) {
            for (const tr of toolResultParts) {
                const content = Array.isArray(tr.content)
                    ? extractText(tr.content as unknown[])
                    : String(tr.content);
                result.push({ role: 'tool', content, tool_call_id: tr.callId });
            }
        } else if (toolCallParts.length > 0) {
            result.push({
                role: 'assistant',
                content: text,
                tool_calls: toolCallParts.map(tc => ({
                    id: tc.callId,
                    function: { name: tc.name, arguments: tc.input }
                }))
            });
        } else {
            const role =
                msg.role === vscode.LanguageModelChatMessageRole.User ? 'user'
                : msg.role === vscode.LanguageModelChatMessageRole.Assistant ? 'assistant'
                : 'system';
            result.push({ role, content: text });
        }
    }
    return result;
}

export function activate(context: vscode.ExtensionContext): void {
    const changeEmitter = new vscode.EventEmitter<void>();

    const provider: vscode.LanguageModelChatProvider<AgntModel> = {
        onDidChangeLanguageModelChatInformation: changeEmitter.event,

        async provideLanguageModelChatInformation(
            options: vscode.PrepareLanguageModelChatModelOptions,
            _token: vscode.CancellationToken
        ): Promise<AgntModel[]> {
            const endpoint = resolveEndpoint(options.configuration as Record<string, unknown> | undefined);
            let resolvedEndpoint = '';
            let data: OllamaTagsResponse | undefined;
            let lastError = '';
            for (const candidate of endpointCandidates(endpoint)) {
                try {
                    const resp = await fetch(`${candidate}/api/tags`);
                    if (!resp.ok) {
                        const detail = (await resp.text()).trim();
                        lastError = `${resp.status}${detail ? `: ${detail.slice(0, 2000)}` : ''}`;
                        continue;
                    }
                    resolvedEndpoint = candidate;
                    data = await resp.json() as OllamaTagsResponse;
                    break;
                } catch (error) {
                    lastError = error instanceof Error ? error.message : String(error);
                }
            }
            if (!data || !resolvedEndpoint) {
                throw new Error(`AGNT Ollama: tags request failed${lastError ? `: ${lastError}` : ''}`);
            }

            const configured = ((options.configuration as Record<string, unknown> | undefined)?.models as string[] | undefined) ?? [];
            const models = data.models ?? [];
            const filtered = configured.length > 0
                ? models.filter(m => configured.some(c => m.name === c || m.name.startsWith(`${c}:`)))
                : models;

            return filtered.map(m => ({
                id: m.name,
                name: m.name,
                vendor: VENDOR,
                family: m.name.split(':')[0],
                version: m.name,
                maxInputTokens: m.max_input_tokens ?? m.context_length ?? 32768,
                maxOutputTokens: 4096,
                capabilities: {
                    imageInput: false,
                    toolCalling: true
                },
                ollamaName: m.name,
                endpoint: resolvedEndpoint
            }));
        },

        async provideLanguageModelChatResponse(
            model: AgntModel,
            messages: readonly vscode.LanguageModelChatRequestMessage[],
            options: vscode.ProvideLanguageModelChatResponseOptions,
            progress: vscode.Progress<vscode.LanguageModelResponsePart>,
            token: vscode.CancellationToken
        ): Promise<void> {
            const abort = new AbortController();
            token.onCancellationRequested(() => abort.abort());

            const tools = (options.tools ?? []).map(t => ({
                type: 'function',
                function: { name: t.name, description: t.description, parameters: t.inputSchema }
            }));

            const resp = await fetch(`${model.endpoint}/api/chat`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({
                    model: model.ollamaName,
                    messages: toOllamaMessages(messages),
                    stream: true,
                    tools: tools.length > 0 ? tools : undefined
                }),
                signal: abort.signal
            });
            if (!resp.ok || !resp.body) {
                const detail = resp.ok ? '' : (await resp.text()).trim();
                throw new Error(`AGNT Ollama: chat request failed with ${resp.status}${detail ? `: ${detail.slice(0, 2000)}` : ''}`);
            }

            const reader = resp.body.getReader();
            const decoder = new TextDecoder();
            let buf = '';
            const processLine = (line: string): boolean => {
                if (!line.trim()) return false;
                try {
                    const chunk = JSON.parse(line) as OllamaChunk;
                    for (const tc of chunk.message?.tool_calls ?? []) {
                        progress.report(new vscode.LanguageModelToolCallPart(
                            tc.id ?? `tc-${Math.random().toString(36).slice(2)}`,
                            tc.function.name,
                            tc.function.arguments
                        ));
                    }
                    if (chunk.message?.content) {
                        progress.report(new vscode.LanguageModelTextPart(chunk.message.content));
                    }
                    return chunk.done === true;
                } catch {
                    return false;
                }
            };

            while (true) {
                const { done, value } = await reader.read();
                if (done) {
                    buf += decoder.decode();
                    if (buf.trim() && processLine(buf)) return;
                    break;
                }
                buf += decoder.decode(value, { stream: true });

                const lines = buf.split(/\r?\n/);
                buf = lines.pop() ?? '';

                for (const line of lines) {
                    if (processLine(line)) return;
                }
            }
        },

        async provideTokenCount(
            _model: AgntModel,
            text: string | vscode.LanguageModelChatRequestMessage,
            _token: vscode.CancellationToken
        ): Promise<number> {
            const source = typeof text === 'string'
                ? text
                : JSON.stringify(toOllamaMessages([text]));
            return Math.ceil(source.length / 4);
        }
    };

    context.subscriptions.push(
        changeEmitter,
        vscode.lm.registerLanguageModelChatProvider(VENDOR, provider),
        vscode.commands.registerCommand('agnt.ollama.refresh', () => changeEmitter.fire())
    );
}

export function deactivate(): void {}
