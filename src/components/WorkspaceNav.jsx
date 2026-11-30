import { useLayoutEffect, useRef } from 'react'

export default function WorkspaceNav({ activeTab, isAdmin, onSelect }) {
  const navRef = useRef(null)
  const lensRef = useRef(null)
  const glassRef = useRef(null)
  const previousTab = useRef(activeTab)

  useLayoutEffect(() => {
    const nav = navRef.current
    const lens = lensRef.current
    const selected = nav.querySelector('[aria-pressed="true"]')
    if (!selected) return

    function positionLens() {
      lens.style.setProperty('--lens-offset', `${selected.offsetLeft}px`)
      lens.style.setProperty('--lens-width', `${selected.offsetWidth}px`)
      nav.dataset.positioned = ''
    }

    positionLens()

    let animation
    const changedTab = previousTab.current !== activeTab
    previousTab.current = activeTab
    if (changedTab && !window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      animation = glassRef.current.animate?.([
        { transform: 'scale(1)', backgroundPosition: '0% 0, center' },
        { transform: 'scale(1.13, 0.91)', offset: 0.32 },
        { transform: 'scale(0.98, 1.025)', offset: 0.77 },
        { transform: 'scale(1)', backgroundPosition: '100% 0, center' },
      ], { duration: 400, easing: 'ease-out' })
    }

    // Changes to labels, font metrics, or available width can move any tab.
    const observer = typeof ResizeObserver === 'undefined' ? null : new ResizeObserver(positionLens)
    nav.querySelectorAll('button').forEach((button) => observer?.observe(button))
    if (observer) observer.observe(nav)
    else window.addEventListener('resize', positionLens)

    return () => {
      animation?.cancel()
      observer?.disconnect()
      if (!observer) window.removeEventListener('resize', positionLens)
    }
  }, [activeTab, isAdmin])

  const tabs = isAdmin
    ? [{ id: 'cleaner', label: 'All jobs' }, { id: 'admin', label: 'Admin' }]
    : [{ id: 'customer', label: 'Book a cleaner' }, { id: 'cleaner', label: 'Cleaner jobs' }]

  return (
    <nav ref={navRef} className="viewNav" aria-label="Wash workspace">
      <span ref={lensRef} className="viewNavLens" aria-hidden="true">
        <span ref={glassRef} className="viewNavGlass" />
      </span>
      {tabs.map(({ id, label }) => (
        <button
          key={id}
          type="button"
          className="viewTab"
          aria-pressed={activeTab === id}
          onClick={() => onSelect(id)}
        >
          {label}
        </button>
      ))}
    </nav>
  )
}
