import { useEffect, useRef, useState } from 'react'
import { dialablePhone } from '../lib/phone'
import { supabase } from '../lib/supabase'

export default function AuthForm({ initialMode = 'signup', initialIntent = 'customer' }) {
  const [mode, setMode] = useState(initialMode)
  const cleanerSignup = initialIntent === 'cleaner'
  const [selectedIntent, setSelectedIntent] = useState(initialIntent)
  const signupIntent = cleanerSignup ? 'cleaner' : selectedIntent
  const [fullName, setFullName] = useState('')
  const [email, setEmail] = useState('')
  const [phone, setPhone] = useState('')
  const [password, setPassword] = useState('')
  const [gender, setGender] = useState('')
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')
  const [errorMessage, setErrorMessage] = useState('')
  const [confirmationEmail, setConfirmationEmail] = useState('')
  const [resendCoolingDown, setResendCoolingDown] = useState(false)
  const pending = useRef(false)
  const emailField = useRef(null)

  useEffect(() => {
    if (!resendCoolingDown) return
    const timer = window.setTimeout(() => setResendCoolingDown(false), 60_000)
    return () => window.clearTimeout(timer)
  }, [resendCoolingDown])

  async function handleSubmit(event) {
    event.preventDefault()
    if (pending.current || (mode === 'signup' && confirmationEmail)) return
    pending.current = true
    setBusy(true)
    setMessage('')
    setErrorMessage('')

    try {
      if (mode === 'signup') {
        if (!fullName.trim()) throw new Error('Enter your full name.')
        const phoneNumber = dialablePhone(phone)
        if (!phoneNumber) throw new Error('Enter a valid phone number, for example +60 12 345 6789.')
        const { data, error } = await supabase.auth.signUp({
          email: email.trim(),
          password,
          options: { data: { full_name: fullName.trim(), gender, phone: phoneNumber, signup_intent: signupIntent } },
        })
        if (error) throw error
        if (!data.session) {
          setConfirmationEmail(email.trim())
          setResendCoolingDown(true)
          setMessage('Check your inbox or spam folder for the confirmation link, then sign in.')
        }
      } else {
        const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password })
        if (error?.code === 'email_not_confirmed') setConfirmationEmail(email.trim())
        if (error) throw error
      }
    } catch (error) {
      setErrorMessage(error.message || 'Unable to complete authentication.')
    } finally {
      pending.current = false
      setBusy(false)
    }
  }

  async function resendConfirmation() {
    if (pending.current || resendCoolingDown || !confirmationEmail) return
    pending.current = true
    setBusy(true)
    setErrorMessage('')
    try {
      const { error } = await supabase.auth.resend({ type: 'signup', email: confirmationEmail })
      if (error) throw error
      setResendCoolingDown(true)
      setMessage('Confirmation requested. Check your inbox and spam folder.')
    } catch (error) {
      setErrorMessage(error.message || 'Could not resend the confirmation. Try again shortly.')
    } finally {
      pending.current = false
      setBusy(false)
    }
  }

  return (
    <section className="authCard" aria-labelledby="auth-title">
      <h1 id="auth-title">{mode === 'signup' ? 'Create your Wash account' : 'Welcome back'}</h1>
      <p>{mode === 'signin' ? 'Sign in to continue to your Wash account.'
        : signupIntent === 'cleaner' ? 'Create an account, then complete your cleaner application for Wash to review.'
          : 'Sign up to request a home cleaning.'}</p>
      <form className="authForm" onSubmit={handleSubmit} aria-busy={busy}>
        {mode === 'signup' && <label>Join Wash as
          {cleanerSignup ? <input readOnly value="Cleaner" /> : (
            <select value={signupIntent} disabled={busy || Boolean(confirmationEmail)} onChange={event => setSelectedIntent(event.target.value)}>
              <option value="customer">Customer</option>
              <option value="cleaner">Cleaner</option>
            </select>
          )}
        </label>}
        {mode === 'signup' && <label>Full name<input required autoComplete="name" value={fullName} onChange={(event) => setFullName(event.target.value)} /></label>}
        <label>Email<input ref={emailField} required type="email" autoComplete="email" value={email} readOnly={busy}
          onChange={event => { setEmail(event.target.value); setConfirmationEmail(''); setMessage(''); setErrorMessage('') }} /></label>
        {mode === 'signup' && <label>Phone number
          <input required type="tel" autoComplete="tel" placeholder="+60 12 345 6789" value={phone} onChange={(event) => setPhone(event.target.value)} />
        </label>}
        <label>Password<input required type="password" minLength={mode === 'signup' ? 8 : undefined} autoComplete={mode === 'signup' ? 'new-password' : 'current-password'} value={password} onChange={(event) => setPassword(event.target.value)} /></label>
        {mode === 'signup' && <label>Gender
          <select required value={gender} onChange={(event) => setGender(event.target.value)}>
            <option value="" disabled>Select your gender</option>
            <option value="male">Male</option>
            <option value="female">Female</option>
          </select>
        </label>}
        {message && <p className="authMessage" role="status">{message}</p>}
        {errorMessage && <p className="authError" role="alert">{errorMessage}</p>}
        {confirmationEmail && <button className="signOut" disabled={busy || resendCoolingDown} type="button" onClick={resendConfirmation}>
          {resendCoolingDown ? 'Resend confirmation available in up to 60 seconds' : 'Resend confirmation email'}
        </button>}
        <button className="checkout" disabled={busy || (mode === 'signup' && Boolean(confirmationEmail))} type="submit">{busy ? 'Please wait…' : mode === 'signup' ? 'Create account' : 'Sign in'}</button>
      </form>
      <button className="authSwitch" type="button" disabled={busy} onClick={() => {
        setMode(mode === 'signup' ? 'signin' : 'signup')
        setMessage('')
        setErrorMessage('')
        setConfirmationEmail('')
        emailField.current?.focus()
      }}>
        {mode === 'signup' ? 'Already have an account? Sign in' : 'New to Wash? Create an account'}
      </button>
    </section>
  )
}
