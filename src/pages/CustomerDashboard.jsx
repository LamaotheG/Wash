import { memo, useCallback, useState } from 'react'
import { isMissingJobReviewSchema } from '../lib/jobReviewSchema'
import { supabase } from '../lib/supabase'
import BookingCleaner from '../components/BookingCleaner'
import { jobScheduleLabel } from '../lib/jobSchedule'
import { useVisibleRefresh } from '../lib/useVisibleRefresh'
import PagedList from '../components/PagedList'

const requestFields = 'id, service_type, floor_area_sqm, requested_duration_minutes, requested_cleaner_count, requested_start_at, city, status'

export default memo(function CustomerDashboard({ customerId, refreshKey }) {
  const [revision, setRevision] = useState(0)
  const [notice, setNotice] = useState('')
  const refresh = useCallback(() => setRevision(value => value + 1), [])
  useVisibleRefresh(refresh, true)

  function onDecision(confirmed) {
    setNotice(confirmed ? 'Cleaner confirmed. They can now see the address and contact details.' : 'Cleaner declined. Your request is available to other cleaners again.')
    refresh()
  }

  const loadRequests = useCallback(async (start, end, signal) => {
    const query = fields => supabase.from('cleaning_requests').select(fields).eq('customer_id', customerId)
      .order('created_at', { ascending: false }).order('id', { ascending: false })
      .range(start, end).abortSignal(signal)
    const result = await query(requestFields + ', moderation_status, booking:bookings(id, status, customer_confirmed_at)')
    return !signal.aborted && isMissingJobReviewSchema(result.error) ? query(requestFields) : result
  }, [customerId])

  return (
    <section className="card requestHistory" id="cleaning-requests" tabIndex={-1}>
      <div className="titleRow"><div className="step">✓</div><div><h2>Your cleaning requests</h2><p>Check for admin approval or confirm a cleaner who has accepted.</p></div></div>
      {notice && <p className="authMessage" role="status">{notice}</p>}
      <PagedList key={refreshKey} revision={revision} keepRowsOnRefresh label="cleaning requests" empty="You haven’t submitted a request yet." loadPage={loadRequests}>
        {request => {
          const booking = request.booking?.status !== 'cancelled' ? request.booking : null
          const awaitingConfirmation = booking?.status === 'accepted' && !booking.customer_confirmed_at
          const status = awaitingConfirmation ? 'Confirm your cleaner'
            : request.status === 'open' && request.moderation_status === 'pending'
              ? 'Pending admin review'
              : request.status === 'open' && request.moderation_status === 'approved'
                ? 'Waiting for a cleaner'
                : request.status === 'assigned' && booking?.customer_confirmed_at
                  ? 'Cleaner confirmed' : request.status.replaceAll('_', ' ')
          return <article className="requestItem" key={request.id}>
            <div>
              <strong>{request.service_type.replaceAll('_', ' ')}</strong>
              <span>{request.floor_area_sqm} m² · {request.requested_duration_minutes} mins · {request.requested_cleaner_count} cleaner(s) · {request.city || 'Area not specified'}</span>
              <span>{jobScheduleLabel(request.requested_start_at)}</span>
              {booking && <BookingCleaner key={booking.id} booking={booking} onDecision={onDecision} />}
            </div>
            <span className="requestStatus">{status}</span>
          </article>
        }}
      </PagedList>
    </section>
  )
})
