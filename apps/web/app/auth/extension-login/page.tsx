import { Suspense } from "react";
import { ExtensionLoginClient } from "@/components/extension-login-client";

export default function ExtensionLoginPage() {
  return (
    <Suspense>
      <ExtensionLoginClient />
    </Suspense>
  );
}
