export function createB07SmokeSteps({
  fixture,
  dumpNodes,
  findNode,
  sh,
  shot,
  sleep,
  step,
  tap,
  tapExact,
  tapText,
  waitFor,
}) {
  const openModels = () => {
    tapText("模型", "Model");
    waitFor("model destination", ["Models", "模型"]);
  };
  const backToSettings = () => {
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("settings", ["Settings", "设置", "設定"]);
  };
  const restoreOrdinary = () => fixture("/__modelAccount", { action: "restoreOrdinary" });
  const openSettings = () => {
    const archived = findNode("已归档", "Archived");
    if (!archived) throw new Error("inbox header missing");
    tap(archived.bounds[2] + 80, 205);
    waitFor("settings", ["Settings", "设置", "設定"]);
  };
  const setTheme = (theme) => {
    tapText("Appearance", "外观", "外觀");
    tapText(theme, theme === "Light" ? "浅色" : "深色", theme === "Light" ? "淺色" : "深色模式");
    sleep(700);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("inbox after appearance", ["Alpha", "Beta"]);
    openSettings();
  };
  const scrollTo = (label, variants) => {
    for (let index = 0; index < 6; index += 1) {
      const hit = findNode(...variants);
      if (hit && hit.bounds[1] >= 0 && hit.bounds[3] < 2100) return hit;
      sh("hdc shell uitest uiInput swipe 540 1500 540 700 350");
      sleep(400);
    }
    throw new Error(`${label} did not scroll into view`);
  };

  return {
    modelAccount() {
      step("model account SSO, pending authorization and ArkWeb return", () => {
        setTheme("Light");
        fixture("/__modelAccount", {
          enabled: true,
          modelAccountOnly: true,
          connected: false,
          linked: false,
        });
        openModels();
        waitFor("model account SSO branch", [
          "Sign in with SSO to use the model account.",
          "请使用 SSO 登录后使用模型账户。",
          "請使用 SSO 登入後使用模型帳戶。",
        ]);
        shot("model-account-sso-light");
        backToSettings();

        fixture("/__modelAccount", { linked: true });
        openModels();
        tapText("Agree and authorize", "同意并前往授权", "同意並前往授權");
        waitFor("model account ArkWeb", ["Complete fake authorization"]);
        shot("model-account-arkweb-light");
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("closed model authorization", ["Authorize again", "重新授权", "重新授權"]);
        backToSettings();

        openModels();
        waitFor("model account pending recovery", [
          "Authorization incomplete.",
          "授权未完成。",
          "授權尚未完成。",
        ]);
        shot("model-account-pending-light");
        tapText("Refresh status", "刷新状态", "重新整理狀態");
        tapText("Authorize again", "重新授权", "重新授權");
        waitFor("model account ArkWeb retry", ["Complete fake authorization"]);
        tapText("Complete fake authorization");
        waitFor("automatic return after model authorization", ["Settings", "设置", "設定"]);
        shot("model-account-authorization-return-light");
        openModels();
        waitFor("model account balance", ["12.50 USD"]);
        waitFor("model account roles", ["Main model", "主模型"]);
      });

      step("model account protocol, limits and themes", () => {
        tapText("API protocol", "API 协议", "API 協定");
        waitFor("API protocol menu", ["Responses"]);
        shot("model-account-protocol-menu-light");
        tapExact("Responses");
        waitFor("saved API protocol", ["Responses"]);
        const state = JSON.parse(fixture("/__modelAccountState"));
        if (
          state.state.apiProtocol !== "responses" ||
          !state.writes.some(
            (row) => row.operation === "settings" && row.body?.apiProtocol === "responses",
          )
        ) {
          throw new Error("model account protocol was not saved");
        }
        shot("model-account-connected-light");
        scrollTo("account model limits", ["Model options", "模型选项", "模型選項"]);
        shot("model-account-roles-limits-light");
        tapText("Model options", "模型选项", "模型選項");
        tapExact("managed-a");
        waitFor("account context limit", ["Context limit", "上下文限制", "上下文長度限制"]);
        scrollTo("account limit fields", [
          "Maximum output tokens",
          "最大输出 token 数",
          "最大輸出 token 數",
        ]);
        shot("model-account-limit-editor-light");
        backToSettings();

        setTheme("Dark");
        openModels();
        waitFor("dark model account", ["12.50 USD"]);
        shot("model-account-connected-dark");
        backToSettings();
        setTheme("Light");

        restoreOrdinary();
        openModels();
        waitFor("ordinary models after account-only policy", ["Main model", "主模型"]);
        shot("models-ordinary-light");
        backToSettings();
      });

      step("managed failed run reacts to late cold-start config", () => {
        fixture("/__modelAccount", {
          enabled: true,
          modelAccountOnly: true,
          connected: true,
          holdNextConfig: true,
        });
        sh("hdc shell 'aa force-stop com.botone.app' ; sleep 1");
        sh("hdc shell 'aa start -a EntryAbility -b com.botone.app' >/dev/null");
        fixture("/__modelAccountWaitForConfig");
        const heldSince = Date.now();
        // Release well before the client's 8s config GET timeout; layout dumps alone can exceed it.
        tapText("Alpha");
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.started",
          runId: "run-managed-cold-config",
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.failed",
          runId: "run-managed-cold-config",
          payload: { error: "401: Invalid API key" },
        });
        let sawOrdinary = false;
        for (;;) {
          const nodes = dumpNodes();
          const texts = nodes.map((node) => node.text).join("\n");
          if (
            nodes.some((node) => node.id === "thread-send") &&
            texts.includes("401: Invalid API key")
          ) {
            if (
              texts.includes("Authorize again") ||
              texts.includes("重新授权") ||
              texts.includes("重新授權")
            ) {
              throw new Error("managed action appeared before config was cached");
            }
            sawOrdinary = true;
            break;
          }
          if (Date.now() - heldSince > 4_500) break;
          sleep(200);
        }
        if (!sawOrdinary) throw new Error("ordinary failure before cold config arrives timed out");
        const released = JSON.parse(fixture("/__modelAccountReleaseConfig"));
        if (!released.ok) throw new Error("cold config was not held when released");
        waitFor("managed action after cold config arrives", [
          "Authorize again",
          "重新授权",
          "重新授權",
        ]);
        shot("cold-config-after");
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("inbox after cold config recovery", ["Alpha", "Beta"]);
        openSettings();
        restoreOrdinary();
      });

      step("managed failed run authorization recovery", () => {
        fixture("/__modelAccount", {
          enabled: true,
          modelAccountOnly: true,
          connected: true,
        });
        openModels();
        waitFor("managed policy before run failure", ["12.50 USD"]);
        backToSettings();
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("inbox before managed run failure", ["Alpha", "Beta"]);
        tapText("Alpha");
        waitFor("managed failure chat", ["thread-send"]);
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.started",
          runId: "run-managed-auth",
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.failed",
          runId: "run-managed-auth",
          payload: { error: "401: Invalid API key" },
        });
        waitFor("managed run authorization action", ["Authorize again", "重新授权", "重新授權"]);
        shot("managed-run-authorize-again-light");
        tapText("Authorize again", "重新授权", "重新授權");
        waitFor("managed run account route", [
          "Authorize the model account to continue.",
          "请授权模型账户以继续。",
          "請授權模型帳戶以繼續。",
        ]);
        shot("managed-run-account-route-light");
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("chat after managed account route", ["Authorize again", "重新授权", "重新授權"]);
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("inbox after managed run failure", ["Alpha", "Beta"]);
        openSettings();
        restoreOrdinary();
        openModels();
        waitFor("ordinary models after managed run failure", ["Main model", "主模型"]);
        backToSettings();
      });

      step("models first-connection classic, credits and subscriptions", () => {
        fixture("/__modelScript", {
          needsModel: true,
          starterCredits: true,
          classicModelPicker: true,
          credentials: [],
          catalog: [
            {
              provider: "fake-credits",
              id: "credits-model",
              label: "Starter model",
              offeringLabel: "Starter credits",
              creditOfferingId: "fake-credits-offering",
              providerName: "Rakazo",
              billing: "credits",
            },
            {
              provider: "fake-oauth",
              id: "subscription-model",
              label: "Subscription model",
              providerName: "Fake Subscription",
              subscriptionName: "Fake Subscription",
              oauthLabel: "Sign in with Fake",
              signIn: "fake",
              auth: "oauth",
              billing: "subscription",
            },
          ],
        });
        openModels();
        waitFor("classic first connection", ["Connect a model", "连接模型", "連線模型"]);
        shot("models-first-classic-light");
        tapText("Connect a model", "连接模型", "連線模型");
        waitFor("credits choice", ["Starter credits"]);
        waitFor("subscription provider", ["Fake Subscription"]);
        shot("models-first-credits-subscriptions-light");
        tapText("Fake Subscription");
        waitFor("subscription connection", ["Sign in with Fake"]);
        shot("models-first-subscription-light");
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("models after subscription", ["Connect a model", "连接模型", "連線模型"]);
        backToSettings();
        restoreOrdinary();
      });

      step("models first-connection popular providers", () => {
        fixture("/__modelScript", {
          needsModel: true,
          classicModelPicker: false,
          credentials: [],
          catalog: [
            {
              provider: "openai",
              id: "openai-model",
              label: "OpenAI model",
              providerName: "OpenAI",
              auth: "key",
            },
          ],
        });
        openModels();
        waitFor("popular first connection", ["OpenAI API"]);
        waitFor("more providers", ["More providers", "更多提供商", "更多供應商"]);
        shot("models-first-providers-light");
        backToSettings();
        restoreOrdinary();
      });
    },
  };
}
