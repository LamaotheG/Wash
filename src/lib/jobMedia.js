import { supabase } from './supabase'
import { jobMediaBucket } from './request'

export function jobAttachments(requestId) {
  return supabase.from('cleaning_request_media')
    .select('object_path, name, kind').eq('request_id', requestId).order('position')
}

export async function loadJobMedia(requestId, signal) {
  const { data: files, error } = await jobAttachments(requestId).abortSignal(signal)
  if (error) throw error
  if (!files.length || signal.aborted) return []

  const paths = files.map(file => file.object_path)
  const { data: links, error: signingError } = await supabase.storage.from(jobMediaBucket).createSignedUrls(paths, 600)
  if (signingError) throw signingError
  const byPath = new Map(links.map(link => [link.path, link.signedUrl]))
  return files.map(file => ({ ...file, url: byPath.get(file.object_path) }))
}
