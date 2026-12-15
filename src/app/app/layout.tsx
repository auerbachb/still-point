"use client";

import { useState, type ReactNode } from "react";
import { LocalWriteFailureContext } from "@/lib/localWriteFailure";

// The catch-all page remounts even on /app → /app/progress after a sit.
// Keep the warning above that boundary until a save succeeds or the user leaves.
export default function AppLayout({ children }: { children: ReactNode }) {
  const failure = useState<string | null>(null);
  return <LocalWriteFailureContext.Provider value={failure}>{children}</LocalWriteFailureContext.Provider>;
}
