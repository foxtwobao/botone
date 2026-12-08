import { Redirect } from "expo-router";
import type { ReactNode } from "react";
import { ActivityIndicator } from "react-native";
import { useModelAccountRouteGuard } from "../lib/model-account-route-guard";
import { LoadFailure } from "./ui/load-failure";

export function ModelAccountRoutes({ children }: { children: ReactNode }) {
  const guard = useModelAccountRouteGuard();
  switch (guard.kind) {
    case "children":
      return children;
    case "loading":
      return <ActivityIndicator />;
    case "failed":
      return <LoadFailure message={guard.message} onRetry={guard.retry} />;
    case "redirect":
      return <Redirect href={guard.href} />;
  }
}
