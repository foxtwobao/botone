/*
 * Copyright (c) 2026 Huawei Device Co., Ltd.
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import { AbilityConstant, Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import BuildProfile from 'BuildProfile';
import { app } from '../app/app-state';
import { installVoice } from '../voice/install';
import { appearance } from '../uikit/theme';
import { foreground } from '../realtime/foreground';
import { i18nStore } from '../i18n/i18n';
import { incomingShare } from '../stores/incoming-share-store';
import { requestSmokeNavigation } from '../app/navigation-smoke';
import { smokeNavigationEnabled } from '../app/navigation-smoke-rules';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // The appearance preference (system/light/dark) is applied by AppearanceStore.init once the
    // window exists; setting a color mode here would override a saved manual choice.
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
    void incomingShare.receive(want);
    if (smokeNavigationEnabled(BuildProfile.DEBUG, app.phase)) requestSmokeNavigation(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    void incomingShare.receive(want);
    if (smokeNavigationEnabled(BuildProfile.DEBUG, app.phase)) requestSmokeNavigation(want);
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    appearance.update(newConfig.colorMode);
    // A system language change re-resolves the catalog when the locale choice is System.
    void i18nStore.systemLocaleChanged();
  }

  onDestroy(): void {
    incomingShare.cancel();
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');
    installVoice(this.context);
    void app.bootstrap(this.context);
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
    foreground.set(true);
  }

  onBackground(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
    foreground.set(false);
  }
}
