import { webview } from '@kit.ArkWeb';

export interface GrokBundleView {
  bots: Object[];
  groups: Object[];
}

interface GrokBundleJson {
  bots?: Object[];
  groups?: Object[];
}

function parseBundleOutput(out: string): GrokBundleView {
  let parsed: GrokBundleJson = {};
  try {
    parsed = JSON.parse(out) as GrokBundleJson;
  } catch (_err) {
    parsed = {};
  }
  const bots: Object[] = parsed.bots !== undefined ? parsed.bots : [];
  const groups: Object[] = parsed.groups !== undefined ? parsed.groups : [];
  return { bots: bots, groups: groups };
}

export class GrokImportEngine {
  private controller: webview.WebviewController = new webview.WebviewController();
  private attached: boolean = false;
  private loaded: boolean = false;

  get webController(): webview.WebviewController {
    return this.controller;
  }

  markAttached(): void {
    this.attached = true;
  }

  markLoaded(): void {
    this.loaded = true;
  }

  private async ensureReady(): Promise<void> {
    if (!this.attached || !this.loaded) {
      throw new Error('Grok parser is not ready');
    }
  }

  private async run(script: string): Promise<string> {
    await this.ensureReady();
    let result = '';
    try {
      result = await this.controller.runJavaScript(script);
    } catch (_err) {
      throw new Error('Grok parser failed');
    }
    return typeof result === 'string' ? result : String(result ?? '');
  }

  async parseBundleText(source: string): Promise<GrokBundleView> {
    const payload = JSON.stringify(source);
    const out = await this.run(`JSON.stringify(grokImport.parseGrokBotBundle(${payload}))`);
    return parseBundleOutput(out);
  }

  async readArchiveBase64(base64: string): Promise<GrokBundleView> {
    const payload = JSON.stringify(base64);
    const out = await this.run(
      `(() => { const text = ${payload}; const bytes = Uint8Array.from(atob(text), (c) => c.charCodeAt(0)); return JSON.stringify(grokImport.readGrokBotArchive(bytes)); })()`,
    );
    return parseBundleOutput(out);
  }

  async exportPrompt(): Promise<string> {
    const out = await this.run('JSON.stringify(grokImport.GROK_BOT_EXPORT_PROMPT)');
    let prompt = '';
    try {
      prompt = JSON.parse(out) as string;
    } catch (_err) {
      prompt = '';
    }
    return prompt;
  }
}

export const grokImportEngine: GrokImportEngine = new GrokImportEngine();
