// Pointer position (-1 to 1) tilts the sign-in card. The styles ignore it for touch and reduced motion.
export function tilt(event) {
  const box = event.currentTarget
  box.style.setProperty('--tilt-x', (event.clientX / window.innerWidth * 2 - 1).toFixed(3))
  box.style.setProperty('--tilt-y', (event.clientY / window.innerHeight * 2 - 1).toFixed(3))
}

export function levelTilt(event) {
  event.currentTarget.style.setProperty('--tilt-x', 0)
  event.currentTarget.style.setProperty('--tilt-y', 0)
}
