import { useEffect, useRef, useState } from 'react'

export default function MediaPreview({ item, onRemove, disabled }) {
  const preview = useRef(null)
  const [failed, setFailed] = useState(false)
  const isVideo = item.kind === 'video'

  useEffect(() => {
    const element = preview.current
    const url = URL.createObjectURL(item.blob)
    element.src = url
    return () => {
      element.removeAttribute('src')
      if (isVideo) element.load()
      URL.revokeObjectURL(url)
    }
  }, [isVideo, item.blob])

  return (
    <li className={isVideo ? 'mediaItem mediaItemVideo' : 'mediaItem'}>
      {isVideo
        ? <video ref={preview} className="preview" preload="none" controls playsInline aria-label={item.name} onError={() => setFailed(true)} />
        : <img ref={preview} className="preview" decoding="async" alt={'Preview of ' + item.name} onError={() => setFailed(true)} />}
      <div className="mediaItemDetails">
        <span title={item.name}>{item.name}</span>
        <button type="button" className="signOut" aria-label={'Remove ' + item.name} disabled={disabled} onClick={() => onRemove(item.id)}>Remove</button>
      </div>
      {failed && <p className="help">This file could not be previewed in your browser.</p>}
    </li>
  )
}
