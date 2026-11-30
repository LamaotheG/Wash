import { useEffect, useRef, useState } from 'react'
import studentCardExample from '../assets/um-student-card-example.jpg'
import { readTabDraft, writeTabDraft } from '../lib/tabDraft'
import { supabase } from '../lib/supabase'
import { dialablePhone } from '../lib/phone'
import { prepareApplicationPhoto } from '../lib/applicationPhoto'

const steps = ['Service area', 'Personal details', 'Experience', 'Review']

const serviceAreas = ['Petaling Jaya', 'Bangsar South', 'Kerinchi', 'UM KK']

export default function CleanerApplication({ user, draft, onDraftChange, onSubmitted }) {
  const draftKey = `wash:cleaner-application:${user.id}`
  const [savedDraft] = useState(() => readTabDraft(draftKey))
  const [step, setStep] = useState(draft?.step ?? 0)
  const [area, setArea] = useState(draft?.area ?? savedDraft.area ?? '')
  const [bio, setBio] = useState(draft?.bio ?? savedDraft.bio ?? '')
  const [phone, setPhone] = useState(draft?.phone ?? '')
  const [studentId, setStudentId] = useState(draft?.studentId ?? '')
  const [cardPhoto, setCardPhoto] = useState(draft?.cardPhoto ?? '')
  const [profilePhoto, setProfilePhoto] = useState(draft?.profilePhoto ?? '')
  const [preparing, setPreparing] = useState(false)
  const [fullName, setFullName] = useState(draft?.fullName ?? null)
  const [hasDraftProfile] = useState(draft?.fullName != null)
  const [attempt, setAttempt] = useState(0)
  const [loadError, setLoadError] = useState(false)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const heading = useRef(null)
  const submitting = useRef(false)
  const navigated = useRef(false)

  useEffect(() => {
    onDraftChange({ step, area, bio, phone, studentId, cardPhoto, profilePhoto, fullName })
    writeTabDraft(draftKey, area || bio ? { area, bio } : null)
  }, [step, area, bio, phone, studentId, cardPhoto, profilePhoto, fullName, draftKey, onDraftChange])

  useEffect(() => {
    if (!preparing && !busy && !cardPhoto && !profilePhoto && !studentId) return
    function warnBeforeReload(event) {
      event.preventDefault()
      event.returnValue = true
    }
    window.addEventListener('beforeunload', warnBeforeReload)
    return () => window.removeEventListener('beforeunload', warnBeforeReload)
  }, [preparing, busy, cardPhoto, profilePhoto, studentId])

  useEffect(() => {
    if (hasDraftProfile) return
    const controller = new AbortController()
    supabase.from('profiles').select('full_name, phone').eq('id', user.id)
      .abortSignal(controller.signal).single().then(({ data, error }) => {
        if (controller.signal.aborted) return
        if (error) return setLoadError(true)
        setFullName(data.full_name || '')
        setPhone(data.phone || '')
      })
    return () => controller.abort()
  }, [user.id, attempt, hasDraftProfile])

  useEffect(() => {
    if (navigated.current) heading.current?.focus()
  }, [step])

  function move(next) {
    navigated.current = true
    setError('')
    setStep(next)
  }

  async function choosePhoto(event, setPhoto) {
    const file = event.target.files?.[0]
    event.target.value = ''
    if (!file) return
    setPreparing(true)
    setError('')
    try {
      setPhoto(await prepareApplicationPhoto(file))
    } catch (err) {
      setError(err.message)
    } finally {
      setPreparing(false)
    }
  }

  function showFieldError(id, message) {
    document.getElementById(id)?.focus()
    setError(message)
  }

  async function advance(event) {
    event.preventDefault()
    if (submitting.current || preparing) return
    if (step === 0 && !area.trim()) return setError('Enter the city or area where you can clean.')
    if (step === 1) {
      if (!fullName?.trim()) return showFieldError('application-name', 'Enter your full name.')
      if (!studentId.trim()) return showFieldError('application-student-id', 'Enter your student ID.')
      if (!dialablePhone(phone)) return showFieldError('application-phone', 'Enter a valid phone number, for example +60 12 345 6789.')
      if (!cardPhoto) return showFieldError('application-student-card', 'Choose a photo of your student card.')
    }
    if (step < 3) return move(step + 1)
    submitting.current = true
    setBusy(true)
    setError('')
    try {
      const result = await supabase.rpc('submit_cleaner_student_application', {
        p_full_name: fullName.trim(), p_phone: phone.trim(), p_student_id: studentId.trim(), p_card_photo: cardPhoto,
        p_profile_photo: profilePhoto || null,
        p_bio: bio.trim() || null, p_service_area: area.trim(),
      })
      if (result.error) throw result.error
      writeTabDraft(draftKey, null)
      onSubmitted({ approval_status: result.data })
    } catch (err) {
      setError((err.message || 'Could not submit your application.') + ' Your entries are still here. Review the error and try again.')
    } finally {
      submitting.current = false
      setBusy(false)
    }
  }

  return <form className="cleanerApplication applicationWizard" onSubmit={advance} aria-busy={busy}
    onKeyDown={event => {
      if (event.key !== 'Escape' || event.defaultPrevented || step === 0 || busy || preparing) return
      if (event.target.matches('input, select, textarea')) return
      event.preventDefault()
      move(step - 1)
    }}>
    <h2>Cleaner application</h2>
    <ol className="applicationSteps" aria-label="Application progress">
      {steps.map((label, index) => <li key={label} aria-current={index === step ? 'step' : undefined} data-complete={index < step}>
        <span className="stepNumber">{index + 1}</span><span>{label}</span>
      </li>)}
    </ol>
    <h3 ref={heading} tabIndex={-1}>{steps[step]}</h3>
    {step === 0 && <>
      {(savedDraft.area || savedDraft.bio) && <p className="historyMessage">Your service area and experience were restored. Re-enter your student ID and attach your photos again after a page reload.</p>}
      <label>Where can you clean?
        <select required value={area} onChange={event => { setArea(event.target.value); setError('') }}>
          <option value="" disabled>Select your service area</option>
          {serviceAreas.map(name => <option key={name} value={name}>{name}</option>)}
        </select>
      </label>
    </>}
    {step === 1 && (fullName !== null ? <>
      <div className="applicationFields">
        <label>Full name
          <input id="application-name" autoComplete="name" required maxLength={150} value={fullName} onChange={event => setFullName(event.target.value)} />
        </label>
        <label>Student ID
          <input id="application-student-id" required maxLength={64} value={studentId} onChange={event => setStudentId(event.target.value)} />
        </label>
      </div>
      <label>Phone number (required)
        <input id="application-phone" type="tel" autoComplete="tel" required value={phone} onChange={event => setPhone(event.target.value)} />
      </label>
      <label>Profile picture (optional)
        <input type="file" accept="image/jpeg,image/png,image/webp" disabled={preparing}
          aria-describedby="profile-photo-help" onChange={event => choosePhoto(event, setProfilePhoto)} />
      </label>
      <p id="profile-photo-help" className="help">Choose a clear photo of yourself. JPG, PNG or WebP, up to 5 MB. Only Wash admins can review it.</p>
      {profilePhoto && <div><img width="144" src={'data:image/jpeg;base64,' + profilePhoto} alt="Selected profile picture" />
        <button type="button" className="signOut" disabled={preparing} onClick={() => setProfilePhoto('')}>Remove profile picture</button></div>}
      <div className="applicationCardUpload">
        <div>
          <label>Student card photo
            <input id="application-student-card" required={!cardPhoto} type="file" accept="image/jpeg,image/png,image/webp" disabled={preparing}
              aria-describedby="card-photo-help" onChange={event => choosePhoto(event, setCardPhoto)} />
          </label>
          <p id="card-photo-help" className="help">Upload a clear photo of the side showing your name and student details. Cover any bank card numbers, expiry date or security code. JPG, PNG or WebP, up to 5 MB. Only Wash admins can review it.</p>
        </div>
        <figure className="applicationCardExample">
          <img src={studentCardExample} width="341" height="560" loading="lazy" decoding="async"
            alt="Front of a UM MySiswa student card with personal details covered" />
          <figcaption>Example UM student card</figcaption>
        </figure>
      </div>
      {preparing && <p role="status">Preparing photo…</p>}
      {cardPhoto && <div><img width="192" src={'data:image/jpeg;base64,' + cardPhoto} alt="Selected student card" />
        <button type="button" className="signOut" disabled={preparing} onClick={() => setCardPhoto('')}>Remove photo</button></div>}
    </> : loadError ? <div><p role="alert">Could not load your profile.</p><button type="button" className="signOut" onClick={() => { setLoadError(false); setAttempt(v => v + 1) }}>Try again</button></div> : <p role="status">Loading your profile…</p>)}
    {step === 2 && <label>Cleaning experience (optional)
      <textarea rows="4" value={bio} onChange={e => setBio(e.target.value)} placeholder="Tell us about homes you’ve cleaned, previous roles, or tasks you know well." />
    </label>}
    {step === 3 && <dl className="applicationReview">
      {[['Service area', area], ['Full name', fullName], ['Student ID', studentId], ['Phone number', phone], ['Student card photo', 'Photo attached'], ['Profile picture', profilePhoto ? 'Photo attached' : ''], ['Experience', bio]].map(([label, value]) =>
        <div key={label}><dt>{label}</dt><dd>{value.trim() || 'Not provided'}</dd></div>)}
    </dl>}
    {error && <p className="authError" role="alert">{error}</p>}
    <div className="applicationControls">
      {step > 0 && <button className="signOut" type="button" disabled={busy || preparing} onClick={() => move(step - 1)}>Back</button>}
      <button className="checkout" type="submit" disabled={busy || preparing || (step === 1 && fullName === null)}>{step < 3 ? 'Next' : busy ? 'Submitting…' : 'Submit application'}</button>
    </div>
  </form>
}
