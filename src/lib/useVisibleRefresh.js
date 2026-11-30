import { useEffect } from 'react'

export function useVisibleRefresh(refresh, enabled) {
  useEffect(() => {
    if (!enabled) return

    function refreshIfVisible() {
      if (!document.hidden) refresh()
    }

    const interval = window.setInterval(refreshIfVisible, 20_000)
    document.addEventListener('visibilitychange', refreshIfVisible)
    return () => {
      window.clearInterval(interval)
      document.removeEventListener('visibilitychange', refreshIfVisible)
    }
  }, [refresh, enabled])
}
