import { loadCachedUser } from "./cachedUser";
import { MAX_AUDIO_BYTES, MAX_CLIPS } from "./encouragement";

export type Clip = { id: string; name: string; audio: ArrayBuffer };
type Change = { add: Clip } | { remove: string } | "clear";

// One record per account. Read and modify in one transaction so two tabs
// cannot use the same final slot or resurrect a deleted clip on save.
export function localClips(ownerId: string, change?: Change): Promise<Clip[]> {
  return new Promise((resolve, reject) => {
    const open = indexedDB.open("stillpoint-encouragement", 1);
    open.onupgradeneeded = () => open.result.createObjectStore("clips");
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const db = open.result;
      const tx = db.transaction("clips", change ? "readwrite" : "readonly");
      db.close();
      const store = tx.objectStore("clips");
      const read = store.get(ownerId);
      let clips: Clip[] = [];
      tx.onabort = () => reject(tx.error);
      tx.oncomplete = () => resolve(clips);
      read.onsuccess = () => {
        // Account adoption or logout can race an IndexedDB open in another
        // tab. Account deletion alone may clean up after credentials are gone.
        if (change !== "clear" && loadCachedUser()?.id !== ownerId) {
          tx.abort();
          return;
        }
        clips = Array.isArray(read.result)
          ? read.result.filter((clip: Clip) => typeof clip?.id === "string" &&
              typeof clip.name === "string" && clip.name.trim() && clip.name.length <= 24 &&
              clip.audio instanceof ArrayBuffer && clip.audio.byteLength > 0 &&
              clip.audio.byteLength <= MAX_AUDIO_BYTES).slice(0, MAX_CLIPS)
          : [];
        if (!change) return;
        if (change === "clear") clips = [];
        else if ("remove" in change) clips = clips.filter(c => c.id !== change.remove);
        else if (clips.length < MAX_CLIPS) clips.push(change.add);
        if (clips.length) store.put(clips, ownerId);
        else store.delete(ownerId);
      };
    };
  });
}
