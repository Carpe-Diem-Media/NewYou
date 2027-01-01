// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/new_you"
import {DesignSystem} from "./design_system"
import navigationFrames from "./frames_navigation"
import discoveryFrames from "./frames_discovery"
import eventsFrames from "./frames_events"
import participantFrames from "./frames_participant"
import commerceFrames from "./frames_commerce"
import supportFrames from "./frames_support"
import {EmailPreview, FrameLibrary, FramePreview} from "./frame_library"
import {AccountPreview, FrameSlider, RomeoCards} from "./interactive_frames"
import {PhotoGallery} from "./photo_gallery"
import {ArticleGuide, ContactPreview} from "./journal_frames"
import {MediaViewer} from "./media_viewer"
import {BmiPreview} from "./bmi_preview"
import {DashboardDetail, DashboardPreviewSearch} from "./dashboard"
import {StudyPlayback} from "./learning_study"
import {LearningOutline, LearningWorkspace} from "./learning_outline"
import "./public_shell"
import topbar from "../vendor/topbar"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const preview = document.querySelector("#design-system[data-live-socket], #dashboard-preview[data-live-socket], #learning[data-live-socket]")
if (preview) {
  // Development views use the sessionless socket and a canonical URL.
  window.history.replaceState(window.history.state, "", preview.dataset.liveUrl + window.location.hash)
}
const liveSocket = new LiveSocket(preview ? preview.dataset.liveSocket : "/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {
    ...colocatedHooks, LearningOutline, LearningWorkspace, StudyPlayback, FramePreview,
    ...navigationFrames, ...discoveryFrames, ...eventsFrames, ...participantFrames, ...commerceFrames, ...supportFrames,
    DesignSystem, DashboardDetail, DashboardPreviewSearch, BmiPreview, PhotoGallery, MediaViewer, EmailPreview,
    ArticleGuide, ContactPreview, FrameLibrary, AccountPreview, FrameSlider, BravoTimeline: FrameSlider, RomeoCards,
  },
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

const pending = document.querySelector("[data-methodology-pending]")
if (pending) {
  let confirmationTimer
  const recovery = document.querySelector("#recover[hidden]")
  document.addEventListener("submit", event => {
    if (!event.target.matches("form[data-methodology]")) return
    window.clearTimeout(confirmationTimer)
    const token = event.target.dataset.recovery
    if (token && recovery) {
      document.querySelectorAll("form[data-recovery] button").forEach(button => {
        button.disabled = true
      })
      recovery.elements.intent.value = token
    }
    pending.hidden = false
    pending.scrollIntoView({block: "nearest"})
    confirmationTimer = window.setTimeout(() => {
      pending.textContent = pending.dataset.unknown
      if (token && recovery) {
        recovery.hidden = false
        recovery.querySelector("button").focus()
      }
    }, 15000)
  })
  window.addEventListener("pageshow", event => {
    if (event.persisted) window.location.replace(location.pathname)
  })
}
