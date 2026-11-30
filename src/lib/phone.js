export function dialablePhone(phone) {
  const number = phone.replace(/[\s().-]/g, '')
  return /^\+?\d{7,15}$/.test(number) ? number : null
}

export function whatsappNumber(number) {
  if (number.startsWith('+')) return number.slice(1)
  if (number.startsWith('00')) return number.slice(2)
  if (number.startsWith('0')) return '60' + number.slice(1)
  return number.startsWith('60') ? number : null
}
