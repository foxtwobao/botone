import { Trans } from "@lingui/react/macro";
import { Button } from "@rakazo/ui-web";
import { useQuery } from "@tanstack/react-query";
import type { ReactNode } from "react";
import { Notice } from "../../components/Notice";
import { PageLoading } from "../../components/PageLoading";
import { errorText } from "../../lib/query/user-error";
import { modelAccountConfigQuery } from "./queries";

/** Only an explicit policy response may expose ordinary provider settings. */
export function ModelAccountGate({
  children,
  fallback,
  retry = false,
}: {
  children: ReactNode;
  fallback: ReactNode;
  retry?: boolean;
}) {
  const config = useQuery(modelAccountConfigQuery);
  if (config.data) return config.data.modelAccountOnly ? children : fallback;
  if (!config.error) return <PageLoading />;
  if (!retry) return <p role="alert">{errorText(config.error)}</p>;
  return (
    <div>
      <Notice tone="error">{errorText(config.error)}</Notice>
      <Button disabled={config.isFetching} onClick={() => void config.refetch()}>
        <Trans>Retry</Trans>
      </Button>
    </div>
  );
}
