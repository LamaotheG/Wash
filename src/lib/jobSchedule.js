const malaysiaTime = new Intl.DateTimeFormat('en-MY', {
  dateStyle: 'medium',
  timeStyle: 'short',
  timeZone: 'Asia/Kuala_Lumpur',
})

export function jobScheduleLabel(value) {
  return value ? `${malaysiaTime.format(new Date(value))} (MYT)` : 'Schedule to be arranged'
}

export function isFutureJobSchedule(value) {
  return value.getTime() > Date.now()
}
