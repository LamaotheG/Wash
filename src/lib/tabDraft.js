// Drafts are scoped to the current browser tab and Wash account.
export function readTabDraft(key) {
  try {
    return JSON.parse(sessionStorage.getItem(key)) ?? {}
  } catch {
    return {}
  }
}

export function writeTabDraft(key, value) {
  try {
    if (value) sessionStorage.setItem(key, JSON.stringify(value))
    else sessionStorage.removeItem(key)
  } catch {
    // The form remains usable when browser storage is unavailable.
  }
}
