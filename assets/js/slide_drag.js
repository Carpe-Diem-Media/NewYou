// Keep touch and trackpad scrolling native. Only mouse drags need a handler.
export function enableSlideDrag(track, signal, show) {
  let drag
  track.addEventListener("pointerdown", event => {
    if (event.pointerType !== "mouse" || event.button !== 0) return
    const width = track.firstElementChild.getBoundingClientRect().width
    drag = {x: event.clientX, left: track.scrollLeft, start: Math.round(track.scrollLeft / width), width}
    track.setPointerCapture(event.pointerId)
    track.dataset.dragging = "true"
  }, {signal})
  track.addEventListener("pointermove", event => {
    if (drag) track.scrollLeft = drag.left + drag.x - event.clientX
  }, {signal})
  track.addEventListener("lostpointercapture", () => {
    if (!drag) return
    const distance = track.scrollLeft - drag.left
    const step = Math.abs(distance) > drag.width * 0.12 ? Math.sign(distance) : 0
    const index = drag.start + step
    drag = null
    delete track.dataset.dragging
    show(index)
  }, {signal})
}
