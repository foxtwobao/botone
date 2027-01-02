// One success tap when a run that was working with the chat in front comes to its end.
import { foreground } from '../../realtime/foreground';
import { hapticSuccess } from '../settings/device/haptics';

export class AnswerFinish {
  private wasWorking: boolean = false;

  settle(working: boolean, active: boolean, status?: string): void {
    if (this.wasWorking && !working && active && foreground.foreground
      && status !== 'failed' && status !== 'cancelled') {
      hapticSuccess();
    }
    this.wasWorking = working;
  }
}
