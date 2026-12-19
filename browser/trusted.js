// IndexedDB can persist non-exportable Web Crypto keys by structured clone.
// One Mac per helper origin. Wait for commit before reporting success.
export async function trustedDevice(action, credential) {
  const db = await new Promise((resolve, reject) => {
    const request = indexedDB.open('c3-devices', 1)
    request.onupgradeneeded = () => request.result.createObjectStore('devices')
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error)
  })
  try {
    return await new Promise((resolve, reject) => {
      const tx = db.transaction('devices', action === 'get' ? 'readonly' : 'readwrite')
      const store = tx.objectStore('devices')
      const request = action === 'save' ? store.put(credential, 'mac') :
        action === 'forget' ? store.delete('mac') : store.get('mac')
      tx.oncomplete = () => resolve(request.result)
      tx.onabort = () => reject(tx.error)
    })
  } finally { db.close() }
}
