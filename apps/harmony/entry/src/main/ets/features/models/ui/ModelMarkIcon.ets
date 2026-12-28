// Model-maker marks beside provider names. Raw SVG preserves the upstream path and winding rule;
// fillColor supplies the brand color, or the theme foreground for OpenAI and unknown providers.
import { appearance } from '../../../uikit/theme';
import { providerModelMark } from '../model-marks';

@ComponentV2
export struct ModelMarkIcon {
  @Param provider: string = '';

  private name(): string {
    const canonical = this.provider === 'openai-codex' ? 'openai' : this.provider;
    if (canonical === 'anthropic' || canonical === 'google' || canonical === 'openrouter'
      || canonical === 'openai') return canonical;
    return 'generic';
  }

  private color(): string {
    return providerModelMark(this.provider)?.color ?? appearance.tokens().foreground;
  }

  build() {
    if (this.name() === 'anthropic') {
      Image($rawfile('model-marks/anthropic.svg'))
        .width(20).height(20).objectFit(ImageFit.Contain).fillColor(this.color())
    } else if (this.name() === 'google') {
      Image($rawfile('model-marks/google.svg'))
        .width(20).height(20).objectFit(ImageFit.Contain).fillColor(this.color())
    } else if (this.name() === 'openrouter') {
      Image($rawfile('model-marks/openrouter.svg'))
        .width(20).height(20).objectFit(ImageFit.Contain).fillColor(this.color())
    } else if (this.name() === 'openai') {
      Image($rawfile('model-marks/openai.svg'))
        .width(20).height(20).objectFit(ImageFit.Contain).fillColor(this.color())
    } else {
      Image($rawfile('model-marks/generic.svg'))
        .width(20).height(20).objectFit(ImageFit.Contain).fillColor(this.color())
    }
  }
}
