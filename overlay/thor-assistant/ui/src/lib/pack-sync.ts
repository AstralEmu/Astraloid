// Opening the Packs tab retries a pass that failed (tk-211b50). The retry runs in
// the service: the page must read the state again right after the request, or
// its polling (which only follows a running pass) never starts and the old
// error stays on screen.
export type PackRetryBridge = {
  isConfigPacksFailed(): boolean
  refreshConfigPacks(): boolean
}

export function retryOnOpen(bridge: PackRetryBridge | undefined, reload: () => void): boolean {
  if (!bridge?.isConfigPacksFailed()) return false
  const started = bridge.refreshConfigPacks()
  reload()
  return started
}
