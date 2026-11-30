import { useEffect, useRef, useState } from 'react'
import { supabase } from '../lib/supabase'
import { dialablePhone, whatsappNumber } from '../lib/phone'

export default function BookingCleaner({ booking, onDecision }) {
  const [open, setOpen] = useState(false)
  const [profile, setProfile] = useState(null)
  const [attempt, setAttempt] = useState(0)
  const [loadError, setLoadError] = useState('')
  const [decisionError, setDecisionError] = useState('')
  const [saving, setSaving] = useState(false)
  const [decision, setDecision] = useState(null)
  const inFlight = useRef(false)
  const confirmed = Boolean(booking.customer_confirmed_at) || decision === 'confirmed'
  const phone = profile?.phone?.trim()
  const callNumber = phone && dialablePhone(phone)
  const chatNumber = callNumber && whatsappNumber(callNumber)
  const initials = profile?.full_name?.trim().split(/\s+/).slice(0, 2).map(part => part[0]).join('').toUpperCase()

  useEffect(() => {
    if (!open) return
    const controller = new AbortController()
    supabase.rpc('get_booking_cleaner_profile', { p_booking_id: booking.id })
      .abortSignal(controller.signal).then(({ data, error }) => {
        if (controller.signal.aborted) return
        if (error || !data) setLoadError('Could not load the cleaner’s profile.')
        else {
          setProfile({ ...data, confirmed })
          setLoadError('')
        }
      })
    return () => controller.abort()
  }, [attempt, booking.id, confirmed, open])

  async function respond(confirm) {
    if (inFlight.current || confirmed || decision) return
    inFlight.current = true
    setSaving(true)
    setDecisionError('')
    try {
      const { error } = await supabase.rpc('respond_to_booking_cleaner', {
        p_booking_id: booking.id, p_confirm: confirm,
      })
      if (error) throw error
      setDecision(confirm ? 'confirmed' : 'declined')
      onDecision(confirm)
    } catch (error) {
      setDecisionError(error.message || 'Could not save your choice.')
    } finally {
      inFlight.current = false
      setSaving(false)
    }
  }

  return (
    <details className="bookingCleaner" onToggle={event => setOpen(event.currentTarget.open)}>
      <summary>View cleaner profile</summary>
      {open && <>
        {!profile && !loadError && <p role="status">Loading cleaner profile…</p>}
        {loadError && <>
          <p className="authError" role="alert">{loadError}</p>
          <button type="button" className="signOut" onClick={() => { setLoadError(''); setAttempt(value => value + 1) }}>Try again</button>
        </>}
        {profile && <>
          <div className="bookingCleanerPortrait">
            {profile.profile_photo
              ? <img className="bookingCleanerPhoto" width="80" height="80"
                  src={'data:image/jpeg;base64,' + profile.profile_photo} alt="Cleaner’s profile photo" />
              : <span className="bookingCleanerInitials" aria-hidden="true">{initials || '—'}</span>}
          </div>
          <dl className="jobDetailsFacts">
            <div><dt>Full name</dt><dd>{profile.full_name || 'Not provided'}</dd></div>
            <div><dt>Service area</dt><dd>{profile.service_area || 'Not provided'}</dd></div>
            <div><dt>Cleaning experience</dt><dd>{profile.bio || 'Not provided'}</dd></div>
          </dl>
          {confirmed && (profile.confirmed ? <div className="accountActions bookingCleanerContact">
            {chatNumber && <a className="landingAction landingActionPrimary" href={`https://wa.me/${chatNumber}`} target="_blank" rel="noopener noreferrer">WhatsApp cleaner</a>}
            {callNumber
              ? <a className="landingAction landingActionSecondary" href={`tel:${callNumber}`}>Call {phone}</a>
              : <p className="historyMessage">{phone || 'The cleaner hasn’t provided a phone number.'}</p>}
          </div> : !loadError && <p className="historyMessage" role="status">Loading cleaner contact details…</p>)}
          {decision === 'declined' && <p className="historyMessage" role="status">Cleaner declined. Updating your requests…</p>}
          {!confirmed && !decision && <>
            <p className="historyMessage">Confirming shares your address, phone number, and job attachments with this cleaner. Declining puts the job back on the board.</p>
            <div className="accountActions">
              <button type="button" className="approveButton" disabled={saving} onClick={() => respond(true)}>Confirm cleaner</button>
              <button type="button" className="rejectButton" disabled={saving} onClick={() => respond(false)}>Decline cleaner</button>
            </div>
            {saving && <p className="historyMessage" role="status">Saving your choice…</p>}
            {decisionError && <p className="authError" role="alert">{decisionError}</p>}
          </>}
        </>}
      </>}
    </details>
  )
}
