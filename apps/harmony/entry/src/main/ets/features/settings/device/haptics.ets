// B10: the three touch feedbacks the mobile app's screens call (native/haptics.ts), on the
// system vibrator. Each fires only while the app is in the foreground and the Haptics switch is
// on; a device without a vibrator, or a system that refuses, keeps the action usable.
import { vibrator } from '@kit.SensorServiceKit';
import { foreground } from '../../../realtime/foreground';
import { devicePreferences } from './device-preferences';

/** Milliseconds of the light impact. The presets are the system's own tick and confirm effects. */
const IMPACT_MS = 18;
const TOUCH: vibrator.VibrateAttribute = { id: 0, usage: 'touch' };

/** One effect on the vibrator; a device without one, or a system that refuses, stays quiet. */
async function vibrate(effect: vibrator.VibrateEffect): Promise<void> {
  try {
    await vibrator.startVibration(effect, TOUCH);
  } catch (err) {
    // No vibrator on this device: the action that asked for the feedback goes on.
  }
}

function supports(effectId: string): boolean {
  try {
    return vibrator.isSupportEffectSync(effectId);
  } catch (err) {
    return false;
  }
}

async function preset(effectId: string, fallbackMs: number): Promise<void> {
  if (supports(effectId)) {
    const effect: vibrator.VibratePreset = { type: 'preset', effectId: effectId };
    await vibrate(effect);
    return;
  }
  const timed: vibrator.VibrateTime = { type: 'time', duration: fallbackMs };
  await vibrate(timed);
}

function perform(effect: () => Promise<void>): void {
  if (!foreground.foreground || !devicePreferences.loaded || !devicePreferences.haptics) {
    return;
  }
  void effect();
}

/** A light tick: a drag passed over a boundary, a reorder position changed. */
export function hapticSelection(): void {
  perform((): Promise<void> => preset('haptic.effect.soft', 12));
}

/** A light tap: a message action opened, a reply sent. */
export function hapticImpact(): void {
  perform(async (): Promise<void> => {
    const timed: vibrator.VibrateTime = { type: 'time', duration: IMPACT_MS };
    await vibrate(timed);
  });
}

/** Something finished: a section, a Space or a group was created, an answer arrived. */
export function hapticSuccess(): void {
  perform((): Promise<void> => preset('haptic.effect.hard', 28));
}
