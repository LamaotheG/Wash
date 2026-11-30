export const jobReviewSetupMessage = 'Wash needs the job review and attachments database update in Supabase.'

export function isMissingJobReviewSchema(error) {
  const message = error?.message ?? ''
  switch (error?.code) {
    case '42703':
    case 'PGRST204':
      return message.includes('moderation_status')
    case '42P01':
    case 'PGRST205':
      return message.includes('cleaning_request_media')
    case 'PGRST202':
      return message.includes('submit_cleaning_request') || message.includes('approve_cleaning_job')
    default:
      return false
  }
}
