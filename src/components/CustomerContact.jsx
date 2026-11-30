import { useEffect, useRef, useState } from 'react'
import { dialablePhone } from '../lib/phone'
import { supabase } from '../lib/supabase'

export default function CustomerContact({ bookingId }) {
  const pending = useRef(null)
  const [loading, setLoading] = useState(false)
  const [phone, setPhone] = useState(undefined)
  const [error, setError] = useState('')

  useEffect(() => () => pending.current?.abort(), [])

  async function showPhone() {
    if (pending.current) return
    const controller = new AbortController()
    pending.current = controller
    setLoading(true)
    setError('')
    try {
      const { data, error } = await supabase.rpc('get_booking_customer_phone', { p_booking_id: bookingId })
        .abortSignal(controller.signal)
      if (error) throw error
      if (!controller.signal.aborted) setPhone(data ?? null)
    } catch {
      if (!controller.signal.aborted) setError('Could not load the customer’s phone number.')
    } finally {
      pending.current = null
      if (!controller.signal.aborted) setLoading(false)
    }
  }

  const callNumber = phone && dialablePhone(phone)

  return (
    <div className="customerContact">
      {phone === undefined && <button type="button" className="signOut" disabled={loading} onClick={showPhone}>
        {loading ? 'Loading phone…' : error ? 'Try again' : 'Show customer phone'}
      </button>}
      {error && <p className="authError" role="alert">{error}</p>}
      {phone === null && <p className="historyMessage" role="status">No customer phone number is available for this booking.</p>}
      {phone && (callNumber
        ? <a href={`tel:${callNumber}`}>Call customer at {phone}</a>
        : <span>Customer phone {phone}</span>)}
    </div>
  )
}
