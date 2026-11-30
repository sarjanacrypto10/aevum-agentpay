import type { NextConfig } from "next";

const config: NextConfig = {
  // The shared config package ships TypeScript source.
  transpilePackages: ["@aevum-kit/aevum"],

  // The root page is the starter-kit setup page ("Is your setup ready for
  // Aevum?") — it checks for a Checkout contract that was never deployed
  // and is not part of this product. Send visitors straight to the real
  // AgentPay UI instead. Temporary (307), so this is reversible.
  async redirects() {
    return [{ source: "/", destination: "/allowance", permanent: false }];
  },
};

export default config;
