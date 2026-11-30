// Downsize photos before rendering a thumbnail or uploading an attachment.
export async function makePhotoPreview(file, maxDimension = 384) {
  const image = new Image()
  const url = URL.createObjectURL(file)
  try {
    image.src = url
    await image.decode()
    const scale = Math.min(1, maxDimension / Math.max(image.naturalWidth, image.naturalHeight))
    const canvas = document.createElement('canvas')
    canvas.width = Math.max(1, Math.round(image.naturalWidth * scale))
    canvas.height = Math.max(1, Math.round(image.naturalHeight * scale))
    canvas.getContext('2d').drawImage(image, 0, 0, canvas.width, canvas.height)
    return (await new Promise(resolve => canvas.toBlob(resolve, 'image/webp', 0.82))) || file
  } catch {
    return file
  } finally {
    image.removeAttribute('src')
    URL.revokeObjectURL(url)
  }
}
