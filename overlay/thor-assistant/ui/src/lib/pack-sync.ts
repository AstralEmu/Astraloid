// Opening the Packs tab retries a pass that failed (tk-211b50). The retry runs in
// the service: the page must read the state again right after the request, or
// its polling (which only follows a running pass) never starts and the old
// error stays on screen.
export type PackRetryBridge = {
  isConfigPacksFailed(): boolean
  refreshConfigPacks(): boolean
}

// How the open tab follows the service (tk-211b50). A pass can start without the
// page asking (the VALIDATED transition, the backoff timer) while the tab shows
// the error of the previous one: a failed state is therefore watched too, slowly,
// else that pass ends unseen and the error stays on screen.
export const POLL_ACTIVE_MS = 1200
export const POLL_FAILED_MS = 3000

export function pollDelay(state: {
  loading: boolean
  checking: boolean
  failed: boolean
}): number | null {
  if (state.loading || state.checking) return POLL_ACTIVE_MS
  return state.failed ? POLL_FAILED_MS : null
}

export function retryOnOpen(bridge: PackRetryBridge | undefined, reload: () => void): boolean {
  if (!bridge?.isConfigPacksFailed()) return false
  const started = bridge.refreshConfigPacks()
  reload()
  return started
}
