"use client";

import { useEffect, useState } from "react";
import { BOX_API_URL } from "@/lib/box-api";

interface Branding {
  productName: string;
  hasLogo: boolean;
  logoUrl: string;
}

const DEFAULT_BRANDING: Branding = {
  productName: "Qreata Box",
  hasLogo: false,
  logoUrl: "/logo.png",
};

let cachedBranding: Branding | null = null;
let fetchPromise: Promise<Branding> | null = null;

function fetchBranding(): Promise<Branding> {
  if (fetchPromise) return fetchPromise;

  fetchPromise = fetch(`${BOX_API_URL}/api/branding`, { cache: "no-store" })
    .then((r) => (r.ok ? r.json() : null))
    .then((data) => {
      if (!data) return DEFAULT_BRANDING;
      const b: Branding = {
        productName: data.productName || DEFAULT_BRANDING.productName,
        hasLogo: data.hasLogo ?? false,
        logoUrl: data.hasLogo ? `${BOX_API_URL}/api/branding/logo` : "/logo.png",
      };
      cachedBranding = b;
      return b;
    })
    .catch(() => DEFAULT_BRANDING);

  return fetchPromise;
}

export function useBranding(): Branding {
  const [branding, setBranding] = useState<Branding>(cachedBranding ?? DEFAULT_BRANDING);

  useEffect(() => {
    if (cachedBranding) {
      setBranding(cachedBranding);
      return;
    }
    void fetchBranding().then(setBranding);
  }, []);

  return branding;
}
