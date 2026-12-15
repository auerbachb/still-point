"use client";

import { createContext, useContext, useState, type Dispatch, type SetStateAction } from "react";

// A refused IndexedDB write cannot reliably be recorded in browser storage.
// Keep just the affected account ID in memory for the lifetime of /app.
export const LocalWriteFailureContext = createContext<
  [string | null, Dispatch<SetStateAction<string | null>>] | null
>(null);

export function useLocalWriteFailure() {
  const shared = useContext(LocalWriteFailureContext);
  const local = useState<string | null>(null);
  return shared ?? local;
}
