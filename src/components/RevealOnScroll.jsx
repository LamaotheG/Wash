import { useEffect, useRef } from 'react'

// The same viewport observer serves every section and is released on last unmount.
let observer
let observed = 0

export default function RevealOnScroll({ as: Element = 'div', className = '', children, ...props }) {
  const elementRef = useRef(null)

  useEffect(() => {
    const element = elementRef.current
    if (!element || !('IntersectionObserver' in window)) return
    observer ??= new IntersectionObserver(entries => {
      for (const { target, isIntersecting } of entries) {
        target.dataset.reveal = isIntersecting ? 'visible' : 'waiting'
      }
    }, { rootMargin: '48px 0px' })
    observed += 1
    observer.observe(element)
    return () => {
      observer.unobserve(element)
      if (--observed === 0) {
        observer.disconnect()
        observer = undefined
      }
      delete element.dataset.reveal
    }
  }, [])

  return (
    <Element
      {...props}
      ref={elementRef}
      className={`revealOnScroll ${className}`.trim()}
    >
      {children}
    </Element>
  )
}
