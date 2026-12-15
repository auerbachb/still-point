import { MAX_CLIPS } from "./encouragement";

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
        clips = read.result ?? [];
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
