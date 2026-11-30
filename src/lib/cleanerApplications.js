import { supabase } from './supabase'

const missingFunction = 'PGRST202'

export async function loadApplicationsPage(start, end, signal) {
  const response = await supabase.rpc('list_cleaner_applications', undefined, { get: true })
    .order('is_pending', { ascending: false })
    .order('created_at', { ascending: false }).order('user_id', { ascending: false })
    .range(start, end).abortSignal(signal)

  if (response.error?.code !== missingFunction || signal.aborted) return response

  // The core schema stores status as text. Page the two groups separately
  // so pending applications still come first on older deployments.
  const { count, error } = await supabase.from('cleaner_profiles')
    .select('user_id', { count: 'exact', head: true }).eq('approval_status', 'pending').abortSignal(signal)
  if (error) return { error }

  function applicationRows() {
    return supabase.from('cleaner_profiles')
      .select('user_id, bio, service_area, approval_status, profile:profiles(full_name, phone)')
      .order('created_at', { ascending: false }).order('user_id', { ascending: false }).abortSignal(signal)
  }

  const pendingCount = count ?? 0
  const groups = []
  if (start < pendingCount) {
    groups.push(applicationRows().eq('approval_status', 'pending').range(start, Math.min(end, pendingCount - 1)))
  }
  if (end >= pendingCount) {
    groups.push(applicationRows().neq('approval_status', 'pending').range(Math.max(0, start - pendingCount), end - pendingCount))
  }

  const results = await Promise.all(groups)
  const failed = results.find(result => result.error)
  if (failed) return failed

  const applications = new Map()
  for (const result of results) {
    for (const { profile, ...application } of result.data) {
      applications.set(application.user_id, { ...application, full_name: profile?.full_name, phone: profile?.phone })
    }
  }
  return { data: Array.from(applications.values()) }
}

export async function reviewCleanerApplication(application, decision) {
  const response = await supabase.rpc('review_cleaner_application', {
    p_user_id: application.user_id,
    p_expected_status: application.approval_status,
    p_decision: decision,
  })
  if (response.error?.code !== missingFunction) return response

  const { data, error } = await supabase.from('cleaner_profiles')
    .update({ approval_status: decision })
    .eq('user_id', application.user_id).eq('approval_status', application.approval_status)
    .select('approval_status').maybeSingle()
  if (error) return { error }
  if (!data) return { error: { message: 'The review could not be saved. Check the current application status and try again.' } }
  return { data: data.approval_status }
}
