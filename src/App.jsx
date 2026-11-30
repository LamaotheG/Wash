import { lazy, Suspense, useLayoutEffect } from 'react'
import { useAuth } from './Auth/useAuth'
import LandingPage from './pages/LandingPage'
import './App.css'
import './Glass.css'
import './Responsive.css'

const Workspace = lazy(() => import('./Workspace'))

export default function App() {
  const { user, loading: authLoading } = useAuth()
  const userId = user?.id

  useLayoutEffect(() => {
    if (!authLoading) window.scrollTo({ top: 0, behavior: 'instant' })
  }, [authLoading, userId])

  if (authLoading) return <div className="shell"><p className="historyMessage" role="status">Loading Wash…</p></div>
  return user ? <Suspense fallback={<div className="shell" role="status">Loading workspace…</div>}><Workspace key={userId} user={user} /></Suspense> : <LandingPage />
}

