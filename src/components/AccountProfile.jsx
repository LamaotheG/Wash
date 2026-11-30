import { useEffect, useRef, useState } from 'react'
import { dialablePhone } from '../lib/phone'
import { supabase } from '../lib/supabase'
import './AccountProfile.css'

export default function AccountProfile({ user, isAdmin }) {
  const dialog = useRef(null)
  const [open, setOpen] = useState(false)
  const [saving, setSaving] = useState(false)

  function openProfile() {
    dialog.current.showModal()
    setOpen(true)
  }

  function closeProfile() {
    if (saving) return
    dialog.current.close()
    setOpen(false)
  }

  return (
    <>
      <button type="button" className="signOut profileButton" title="Edit profile" aria-label="Edit profile"
        aria-haspopup="dialog" aria-controls="account-profile" onClick={openProfile}>
        <span className="profileIcon" aria-hidden="true" />
      </button>
      <dialog className="profileDialog" id="account-profile" ref={dialog} aria-labelledby="profile-title"
        onCancel={event => { event.preventDefault(); closeProfile() }}>
        <div className="profileDialogHeader">
          <div><h2 id="profile-title">Your profile</h2><p>{user.email}</p></div>
          <button type="button" className="signOut" disabled={saving} onClick={closeProfile}>Close</button>
        </div>
        {open && <ProfileFields userId={user.id} isAdmin={isAdmin} saving={saving} setSaving={setSaving} />}
      </dialog>
    </>
  )
}

function ProfileFields({ userId, isAdmin, saving, setSaving }) {
  const [profile, setProfile] = useState(null)
  const [attempt, setAttempt] = useState(0)
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')
  const [cleanerStatus, setCleanerStatus] = useState(null)

  useEffect(() => {
    const controller = new AbortController()
    supabase.from('profiles').select('full_name, phone').eq('id', userId)
      .abortSignal(controller.signal).single().then(({ data, error }) => {
        if (controller.signal.aborted) return
        if (error) setError('Could not load your profile. Please try again.')
        else setProfile({ full_name: data.full_name, phone: data.phone ?? '' })
      })
    return () => controller.abort()
  }, [userId, attempt])

  useEffect(() => {
    if (isAdmin) return
    const controller = new AbortController()
    supabase.from('cleaner_profiles').select('approval_status').eq('user_id', userId)
      .abortSignal(controller.signal).maybeSingle().then(({ data, error }) => {
        if (!controller.signal.aborted && !error) setCleanerStatus(data?.approval_status)
      })
    return () => controller.abort()
  }, [isAdmin, userId])

  function changeField(event) {
    const { name, value } = event.target
    setProfile(previous => ({ ...previous, [name]: value }))
    setError('')
    setMessage('')
  }

  async function saveProfile(event) {
    event.preventDefault()
    if (saving) return
    setMessage('')
    const phone = profile.phone.trim()
    if (!dialablePhone(phone)) {
      setError('Enter a valid phone number, for example +60 12 345 6789.')
      return
    }

    setSaving(true)
    setError('')
    try {
      const { error } = await supabase.from('profiles')
        .update({ full_name: profile.full_name.trim(), phone })
        .eq('id', userId).select('id').single()
      if (error) throw error
      setMessage('Profile saved.')
    } catch {
      setError('Could not save your profile. Please try again.')
    } finally {
      setSaving(false)
    }
  }

  if (!profile) return error ? (
    <>
      <p className="authError" role="alert">{error}</p>
      <button type="button" className="signOut" onClick={() => { setError(''); setAttempt(attempt + 1) }}>Try again</button>
    </>
  ) : <p className="historyMessage" role="status">Loading your profile…</p>

  return (
    <form className="authForm" onSubmit={saveProfile}>
      <p className="help"><strong>Account access</strong> · {isAdmin ? 'Admin · Customer' : cleanerStatus === 'approved' ? 'Customer · Cleaner' : 'Customer'}</p>
      <label>Full name<input type="text" name="full_name" autoComplete="name" value={profile.full_name} onChange={changeField} disabled={saving} /></label>
      <label>Phone number (required)<input required type="tel" name="phone" autoComplete="tel" value={profile.phone}
        onChange={changeField} placeholder="+60 12 345 6789" aria-describedby="profile-phone-help" disabled={saving} /></label>
      <p id="profile-phone-help" className="help">Your assigned cleaner can see this number to contact you about an active booking.</p>
      {error && <p className="authError" role="alert">{error}</p>}
      {message && <p className="authMessage" role="status">{message}</p>}
      <button type="submit" className="checkout" disabled={saving}>{saving ? 'Saving…' : 'Save profile'}</button>
    </form>
  )
}
