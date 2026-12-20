import { Trans } from "@lingui/react/macro";
import { Button } from "@rakazo/ui-web";
import { useQuery } from "@tanstack/react-query";
import { useSearchParams } from "react-router-dom";
import { queryClient } from "../../lib/query/query";
import { withShellOverlay } from "../shell/shell-overlay-url";
import { AccountI18n } from "./AccountI18n";
import { modelAccountConfigQuery } from "./queries";

export function useAccountAuthError(kind?: string) {
  // The shell already loads the account policy. A saved run error alone cannot identify the key.
  const { data } = useQuery({ ...modelAccountConfigQuery, enabled: false }, queryClient);
  return kind === "auth" && data?.enabled && data.modelAccountOnly;
}

export function AccountAuthError() {
  const [, setParams] = useSearchParams();
  function authorize() {
    setParams((current) => {
      const next = withShellOverlay(current, {
        kind: "settings",
        section: "models",
        spaceId: null,
      });
      next.set("modelAccountError", "authorization_required");
      return next;
    });
  }
  return (
    <AccountI18n>
      <Trans>Authorize the model account to continue.</Trans>{" "}
      <Button
        type="button"
        variant="link"
        data-testid="composer-error-action"
        onClick={authorize}
        className="h-auto p-0 font-medium text-inherit underline underline-offset-2 hover:text-foreground"
      >
        <Trans>Authorize again</Trans>
      </Button>
    </AccountI18n>
  );
}
