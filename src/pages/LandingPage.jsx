import { useLayoutEffect, useRef, useState } from 'react'
import AuthForm from '../Auth/AuthForm'
import RevealOnScroll from '../components/RevealOnScroll'
import { dialablePhone } from '../lib/phone'
import livingRoom from '../assets/wash-living-room-1100.webp'
import mediumLivingRoom from '../assets/wash-living-room-800.webp'
import smallLivingRoom from '../assets/wash-living-room-560.webp'
import './LandingPage.css'

const contactPhone = '+60 17-402 2396'
const contactNumber = dialablePhone(contactPhone)

const steps = [
  { title: 'Choose a service', description: 'Pick routine home cleaning, bathroom cleaning, or a deep clean with sofa care.' },
  { title: 'See your estimate', description: 'Enter your floor area, choose a duration, and select how many cleaners you need.' },
  { title: 'Send your request', description: 'Submit your request for a cleaner to accept and check its status in your Wash account.' },
]

const faqs = [
  { question: 'Where does Wash operate?', answer: 'Wash is based in Petaling Jaya and serves homes, condos, and rental units across PJ.' },
  { question: 'How do I request a cleaning?', answer: 'Create a Wash account, enter the cleaning address, and choose a service, floor area, duration, and number of cleaners. Review your estimate before you submit.' },
  { question: 'How is my estimate calculated?', answer: 'The estimate uses the service you select, the size of the space, the cleaning duration, and the number of cleaners you request.' },
  { question: 'Can I add photos or videos?', answer: 'Yes. You can add up to eight files to help show what needs cleaning. Each video must be under 5 MB.' },
  { question: 'What happens after I send a request?', answer: 'Wash reviews your request before publishing it for approved cleaners to accept. You can check its status in your Wash account.' },
]

const testimonials = [
  { title: 'A clean room on a student budget', quote: 'I could see the estimate before sending my request, so I knew what fit my budget.', scenario: 'Student room' },
  { title: 'A deep clean with clear instructions', quote: 'Adding photos made it easy to show which areas needed the most attention.', scenario: 'Condo deep clean' },
  { title: 'One less thing to track', quote: 'I could check my request status while I got the rest of the unit ready.', scenario: 'Rental unit' },
  { title: 'A little help with the bathroom', quote: 'I could choose a bathroom clean without booking time for the whole apartment.', scenario: 'Bathroom cleaning' },
  { title: 'Time to plan around classes', quote: 'Choosing the cleaning duration helped me figure out what would fit between lectures.', scenario: 'Shared apartment' },
]

function TestimonialCards({ duplicate = false }) {
  return (
    <ul className="landingTestimonialCards" aria-hidden={duplicate || undefined}>
      {testimonials.map(({ title, quote, scenario }) => (
        <li className="landingTestimonialCard" key={title}>
          <p className="landingTestimonialScenario">{scenario}</p>
          <h3>{title}</h3>
          <blockquote><p>“{quote}”</p></blockquote>
          <p className="landingTestimonialExample">Fictional example</p>
        </li>
      ))}
    </ul>
  )
}

function TestimonialSlideshow() {
  return (
    <RevealOnScroll as="section" id="testimonials" className="landingGuide landingTestimonials"
      aria-labelledby="landing-testimonials-title">
      <div className="landingTestimonialHeader">
        <h2 id="landing-testimonials-title">Testimonials</h2>
        <p>Fictional examples of what using Wash could look like.</p>
      </div>
      <div className="landingTestimonialViewport" tabIndex={0}
        role="group" aria-label="Testimonial examples">
        <div className="landingTestimonialTrack">
          <TestimonialCards />
          <TestimonialCards duplicate />
        </div>
      </div>
    </RevealOnScroll>
  )
}

export default function LandingPage() {
  const [authMode, setAuthMode] = useState(null)
  const [signupIntent, setSignupIntent] = useState('customer')
  const mainRef = useRef(null)
  const moved = useRef(false)

  useLayoutEffect(() => {
    if (!moved.current) return
    mainRef.current.focus({ preventScroll: true })
    window.scrollTo({ top: 0, behavior: 'instant' })
  }, [authMode])

  function show(nextMode, intent = 'customer') {
    moved.current = true
    setSignupIntent(intent)
    setAuthMode(nextMode)
  }

  return (
    <div className="shell landingShell" id="page-top">
      <header className="topbar landingHeader">
        <a className="brand brandTop" href="#page-top" aria-label="Wash, back to top">
          <img className="logo" src="/favicon.svg?v=cobalt" alt="" width="44" height="44" /><span className="brandname">Wash</span>
        </a>
        {authMode ? (
          <button className="landingAction landingActionSecondary" type="button" onClick={() => show(null)}>Back to home</button>
        ) : (
          <>
            <nav className="landingNav" aria-label="Main navigation">
              <a className="landingNavLink" href="#how-wash-works">How it works</a>
              <a className="landingNavLink" href="#about-us">About us</a>
              <a className="landingNavLink" href="#faq">FAQ</a>
              <a className="landingNavLink" href="#trust-and-safety">Trust &amp; Safety</a>
              <a className="landingNavLink" href="#testimonials">Testimonials</a>
              <a className="landingNavLink" href="#contact-us">Contact us</a>
            </nav>
            <button className="landingAction landingActionSecondary" type="button" onClick={() => show('signin')}>Sign in</button>
          </>
        )}
      </header>

      <main key={authMode ? 'auth' : 'landing'} className="landingMain" ref={mainRef} tabIndex={-1}
        aria-labelledby={authMode ? 'auth-title' : 'landing-title'}
      >
        {authMode ? <AuthForm initialMode={authMode} initialIntent={signupIntent} /> : (
          <>
            <section className="landingHero" aria-labelledby="landing-title">
              <div className="landingIntro">
                <h1 id="landing-title">A cleaner home.<br /><span>More time for you.</span></h1>
                <p>Wash connects you with cleaners for everyday upkeep and deeper cleans. Choose the service you need and see an estimate before you send a request.</p>
                <div className="landingActions">
                  <button className="landingAction landingActionPrimary" type="button" onClick={() => show('signup', 'customer')}>Book a service</button>
                </div>
              </div>
              <RevealOnScroll className="landingPhoto">
                <img src={livingRoom} srcSet={smallLivingRoom + ' 560w, ' + mediumLivingRoom + ' 800w, ' + livingRoom + ' 1100w'} sizes="(max-width: 760px) 88vw, (max-width: 1280px) 42vw, 520px" width="1100" height="1100" decoding="async" alt="Sunlit living room with warm stone finishes, a graphite sofa, and a cobalt cushion" fetchPriority="high" />
              </RevealOnScroll>
            </section>

            <RevealOnScroll as="section" id="how-wash-works" className="landingGuide" aria-labelledby="landing-guide-title">
              <h2 id="landing-guide-title">How Wash works</h2>
              <ol className="landingSteps">
                {steps.map(({ title, description }) => (
                  <li key={title}>
                    <h3>{title}</h3>
                    <p>{description}</p>
                  </li>
                ))}
              </ol>
            </RevealOnScroll>

            <RevealOnScroll as="section" id="about-us" className="landingGuide" aria-labelledby="landing-about-title">
              <h2 id="landing-about-title">About us</h2>
              <div className="landingAbout">
                <p>Wash is a student-run cleaning service founded by University of Malaya students and based in Petaling Jaya. We clean homes, condos, and rental units across PJ, including regular cleaning, deep cleaning, and move-in/move-out cleaning. Our goal is simple: reliable service, clear pricing, and a spotless result every time.</p>
              </div>
            </RevealOnScroll>

            <RevealOnScroll as="section" id="faq" className="landingGuide" aria-labelledby="landing-faq-title">
              <h2 id="landing-faq-title">Frequently asked questions</h2>
              <div className="landingFaq">
                {faqs.map(({ question, answer }) => (
                  <details key={question}>
                    <summary>{question}</summary>
                    <p>{answer}</p>
                  </details>
                ))}
              </div>
            </RevealOnScroll>

            <RevealOnScroll as="section" id="trust-and-safety" className="landingGuide landingTrust" aria-labelledby="landing-trust-title">
              <div className="landingTrustIntro">
                <p className="landingTrustLabel">Trust &amp; Safety</p>
                <h2 id="landing-trust-title">Know who you’re booking.</h2>
                <p>Wash reviews cleaner applications and lets you choose whether to confirm the cleaner who accepts your job.</p>
              </div>
              <ul className="landingTrustCards">
                <li>
                  <h3>Cleaners apply first</h3>
                  <p>Applicants submit their student ID and a student card photo. A Wash admin reviews the application before the cleaner can accept jobs.</p>
                </li>
                <li>
                  <h3>You confirm your cleaner</h3>
                  <p>Review the cleaner’s profile, service area, and experience before deciding whether to confirm the booking.</p>
                </li>
                <li>
                  <h3>Your address stays private</h3>
                  <p>Cleaners see the general area before accepting. The assigned cleaner gets the full address and your contact details after you confirm.</p>
                </li>
                <li>
                  <h3>Help with your booking</h3>
                  <p>If you have a concern before or after a clean, <a href="#contact-us">contact Wash</a> with your booking details.</p>
                </li>
              </ul>
            </RevealOnScroll>

            <TestimonialSlideshow />

            <RevealOnScroll as="section" className="landingGuide landingCleanerJoin" aria-labelledby="landing-join-cleaner-title">
              <div className="landingCleanerJoinCopy">
                <h2 id="landing-join-cleaner-title">Join Wash as a cleaner</h2>
                <p>Apply to clean with Wash. Once approved, browse local jobs and choose the ones that fit your schedule.</p>
              </div>
              <button className="landingAction landingActionSecondary" type="button" onClick={() => show('signup', 'cleaner')}>Apply to join</button>
            </RevealOnScroll>

            <RevealOnScroll as="section" id="contact-us" className="landingGuide" aria-labelledby="landing-contact-title">
              <h2 id="landing-contact-title">Contact us</h2>
              <div className="landingAbout landingContact">
                <p>Have a question about booking or want a quote? Get in touch with Wash.</p>
                <div className="landingActions">
                  <a className="landingAction landingActionPrimary" href={`https://wa.me/${contactNumber.slice(1)}`}>Message us on WhatsApp</a>
                  <a className="landingAction landingActionSecondary" href={`tel:${contactNumber}`}>Call {contactPhone}</a>
                </div>
              </div>
            </RevealOnScroll>
          </>
        )}
      </main>
      <footer>Wash · Home cleaning marketplace</footer>
    </div>
  )
}
