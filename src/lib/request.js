import { supabase } from './supabase'
import { makePhotoPreview } from './photoPreview'
import { isMissingJobReviewSchema, jobReviewSetupMessage } from './jobReviewSchema'

export const jobMediaBucket = 'wash-job-media'
const mediaExtensions = {
  'image/webp': 'webp', 'image/jpeg': 'jpg', 'image/png': 'png', 'image/avif': 'avif',
  'video/mp4': 'mp4', 'video/webm': 'webm', 'video/quicktime': 'mov', 'video/x-m4v': 'm4v',
  'video/ogg': 'ogv', 'video/3gpp': '3gp',
}

export async function createCleaningRequest(request, { userId, submissionId, media }) {
  const bucket = supabase.storage.from(jobMediaBucket)
  const attemptedPaths = []
  const attachments = []
  try {
    for (const [index, item] of media.entries()) {
      const blob = item.kind === 'photo' ? await makePhotoPreview(item.file, 1600) : item.blob
      const nameExtension = item.name.split('.').at(-1)?.toLowerCase()
      const blobType = blob.type.split(';')[0]
      const contentType = blobType && blobType !== 'application/octet-stream' ? blobType
        : Object.keys(mediaExtensions).find(type => mediaExtensions[type] === nameExtension)
      const extension = mediaExtensions[contentType]
      const expectedType = item.kind === 'photo' ? 'image/' : 'video/'
      if (!extension || !contentType.startsWith(expectedType) || !blob.size || blob.size >= 5_000_000) {
        throw new Error(`Could not prepare ${item.name}. Use a supported photo or video under 5 MB.`)
      }
      const path = `${userId}/${submissionId}/${index}.${extension}`
      attemptedPaths.push(path)
      const upload = blob.type === contentType ? blob : new Blob([blob], { type: contentType })
      const { error } = await bucket.upload(path, upload, { contentType, cacheControl: '60' })
      if (error && error.status !== 409 && error.statusCode !== '409'
        && !['ResourceAlreadyExists', 'Duplicate'].includes(error.code)) throw error
      attachments.push({ path, name: item.name })
    }
  } catch (error) {
    if (attemptedPaths.length) await bucket.remove(attemptedPaths)
    if (error.code === 'NoSuchBucket') throw new Error(jobReviewSetupMessage, { cause: error })
    throw error
  }

  const { data, error } = await supabase.rpc('submit_cleaning_request', {
    p_submission_id: submissionId,
    p_service_type: request.serviceType,
    p_floor_area_sqm: request.floorAreaSqm,
    p_duration_minutes: request.durationMinutes,
    p_cleaner_count: request.cleanerCount,
    p_requested_start_at: request.requestedStartAt || null,
    p_city: request.city,
    p_address_line_1: request.addressLine1,
    p_address_line_2: request.addressLine2 || null,
    p_postcode: request.postcode,
    p_address_city: request.addressCity,
    p_media: attachments,
  })

  if (error) {
    // A transport error can arrive while Postgres is committing. The same
    // submission ID and paths let the customer retry without losing files.
    if (attemptedPaths.length && error.code) await bucket.remove(attemptedPaths)
    if (isMissingJobReviewSchema(error)) throw new Error(jobReviewSetupMessage, { cause: error })
    throw error
  }
  return data
}
