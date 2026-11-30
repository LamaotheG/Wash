import './AdminPages.css'

export default function AdminPageHeader({ title, photo, children }) {
  return (
    <header className="card adminIntro">
      <div><h1>{title}</h1><p>{children}</p></div>
      <img src={photo} alt="" />
    </header>
  )
}
