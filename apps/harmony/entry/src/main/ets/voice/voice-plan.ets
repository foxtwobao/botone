// The voice plan (M7): a port of mobile's lib/calls/voice-call-entry.ts, the part that chooses
// where speech goes before anything listens or speaks. The device's own voice is used when it is
// on and the recognizer can run; otherwise the server's voice provider, when one is set up;
// otherwise nothing, and the caller is sent to the voice settings. A device-voice read failure
// counts as on, like mobile: a local-only reply must never take the hosted path by accident.
// Pure (every read is injected); pinned by the layer-2 voice fixture.
export interface VoiceStatusView {
  ready: boolean;
  transcribe: boolean;
}

export interface VoicePlanDeps {
  autoLanguage?: boolean;
  loadDeviceVoiceEnabled: () => Promise<boolean>;
  dictationAvailable: () => Promise<boolean>;
  loadVoiceStatus: () => Promise<VoiceStatusView>;
}

interface DevicePlan {
  kind: string;
  transcribe: boolean;
}

interface ProviderPlan {
  kind: string;
  transcribe: boolean;
}

/** `settings` when no voice is set up, `dictation` when there is none that can hear. */
interface MissingPlan {
  kind: string;
}

export type VoiceCallPlan = DevicePlan | ProviderPlan | MissingPlan;

/** Chooses the call input/output path before any provider setup is required. */
export async function resolveVoiceCallPlan(deps: VoicePlanDeps, purpose: string = 'call'): Promise<VoiceCallPlan> {
  let deviceVoiceEnabled = false;
  try {
    deviceVoiceEnabled = await deps.loadDeviceVoiceEnabled();
  } catch (err) {
    deviceVoiceEnabled = true;
  }

  const autoLanguage = purpose === 'call' && deps.autoLanguage === true;
  const deviceDictationAvailable =
    deviceVoiceEnabled && !autoLanguage && (await deps.dictationAvailable());
  if (deviceVoiceEnabled && deviceDictationAvailable) {
    const device: DevicePlan = { kind: 'device', transcribe: false };
    return device;
  }

  const status = await deps.loadVoiceStatus();
  if (autoLanguage && !status.transcribe) {
    const missing: MissingPlan = { kind: 'dictation' };
    return missing;
  }
  if (deviceVoiceEnabled && autoLanguage) {
    const device: DevicePlan = { kind: 'device', transcribe: status.transcribe };
    return device;
  }
  if (purpose === 'dictation') {
    if (status.transcribe) {
      const provider: ProviderPlan = { kind: 'provider', transcribe: true };
      return provider;
    }
    const canDictate = deviceVoiceEnabled
      ? deviceDictationAvailable
      : await deps.dictationAvailable();
    if (canDictate) {
      const device: DevicePlan = { kind: 'device', transcribe: false };
      return device;
    }
    const missing: MissingPlan = { kind: 'dictation' };
    return missing;
  }
  if (!status.ready) {
    const missing: MissingPlan = { kind: deviceVoiceEnabled ? 'dictation' : 'settings' };
    return missing;
  }

  if (!status.transcribe) {
    const canDictate = deviceVoiceEnabled
      ? deviceDictationAvailable
      : await deps.dictationAvailable();
    if (!canDictate) {
      const missing: MissingPlan = { kind: 'dictation' };
      return missing;
    }
  }

  const provider: ProviderPlan = { kind: 'provider', transcribe: status.transcribe };
  return provider;
}
