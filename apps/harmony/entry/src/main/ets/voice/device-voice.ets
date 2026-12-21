// The device-voice choice (M7): a port of mobile's lib/voice/device-voice.ts. Off until someone
// turns it on in Voice settings. Upgrades keep a legacy "1" choice when a hosted provider is
// already ready, so opted-in local-only replies are never sent offsite; with no provider ready
// the old auto-default resets to off. A deliberate off saves "cloud", which also answers the
// older preference's confirmation, and a deliberate on clears that legacy key. A choice still
// being saved is what a read sees, never a default written over it. The store and the server
// read are injected (the app's preferences file and the voice status RPC); the layer-2 voice
// fixture is generated from the real mobile module.
export const DEVICE_VOICE_KEY = 'rakazo.device-voice.opt-in';
const LEGACY_DEVICE_VOICE_KEY = 'rakazo.device-voice';

/** A small key/value store for voice choices: the app's preferences file. */
export interface VoiceChoiceStore {
  get: (key: string) => Promise<string | null>;
  put: (key: string, value: string) => Promise<void>;
  'delete': (key: string) => Promise<void>;
}

let store: VoiceChoiceStore | null = null;
let statusReady: (() => Promise<boolean>) | null = null;

/** The app installs its preferences file and the voice status read at start. */
export function setDeviceVoiceStore(next: VoiceChoiceStore | null): void {
  store = next;
}

export function setVoiceStatusReader(read: (() => Promise<boolean>) | null): void {
  statusReady = read;
}

/** Counts explicit choices, so a default worked out meanwhile never overwrites one. */
let choices = 0;
let lastWrite: Promise<void> = Promise.resolve();
let choiceSaving: Promise<void> | undefined;
const choiceListeners: Set<() => void> = new Set<() => void>();

/** Saves the choice: '1' on, '0' the reset default, 'cloud' a deliberate off. Turning it on
 *  clears the legacy key, whose answer is worked out once and then owned by this one. */
function write(value: string, confirmDevice: boolean = false): Promise<void> {
  const next = lastWrite.then(async (): Promise<void> => {
    if (store !== null) {
      // Previous builds only recognize '1'. Keep the local choice safe even if cleanup fails.
      await store.put(DEVICE_VOICE_KEY, value);
      if (confirmDevice) {
        await store.delete(LEGACY_DEVICE_VOICE_KEY);
      }
    }
  });
  lastWrite = next.then((): void => undefined, (): void => undefined);
  return next;
}

export async function loadDeviceVoiceEnabled(): Promise<boolean> {
  // A choice still being written must be what this read sees, not a default written over it.
  if (choiceSaving !== undefined) {
    await choiceSaving;
  }
  const seen = choices;
  let stored: string | null = null;
  if (store !== null) {
    stored = await store.get(DEVICE_VOICE_KEY);
  }
  if (stored) {
    return stored === '1';
  }
  let legacy: string | null = null;
  if (store !== null) {
    legacy = await store.get(LEGACY_DEVICE_VOICE_KEY);
  }
  if (legacy !== '1') {
    return false;
  }
  let ready = false;
  try {
    ready = statusReady !== null ? await statusReady() : false;
  } catch (err) {
    return true;
  }
  if (choices !== seen) {
    return loadDeviceVoiceEnabled();
  }
  try {
    await write(ready ? '1' : '0');
  } catch (err) {
    // A migration that cannot be saved is worked out again next time.
  }
  return ready;
}

// Older builds copied both automatic and deliberate device choices into the opt-in key.
export async function needsDeviceVoiceConfirmation(): Promise<boolean> {
  if (choiceSaving !== undefined) {
    await choiceSaving;
  }
  let stored: string | null = null;
  if (store !== null) {
    stored = await store.get(DEVICE_VOICE_KEY);
  }
  if (stored === 'cloud') {
    return false;
  }
  let legacy: string | null = null;
  if (store !== null) {
    legacy = await store.get(LEGACY_DEVICE_VOICE_KEY);
  }
  return legacy === '1';
}

export async function saveDeviceVoiceEnabled(on: boolean): Promise<void> {
  choices += 1;
  const saved = on ? write('1', true) : write('cloud');
  const settled = lastWrite;
  choiceSaving = settled;
  void settled.then((): void => {
    if (choiceSaving === settled) {
      choiceSaving = undefined;
    }
  });
  for (const listener of choiceListeners) {
    try {
      listener();
    } catch (err) {
      // One listener that fails must not keep the others from hearing the choice.
    }
  }
  return saved;
}

export function subscribeDeviceVoiceChoice(listener: () => void): () => void {
  choiceListeners.add(listener);
  return (): void => {
    choiceListeners.delete(listener);
  };
}
