<template>
  <section
    aria-label="Sign this agreement"
    class="portal-approval"
  >
    <div class="portal-approval-heading">
      <strong>{{ label }}</strong>
      <span>{{ Math.min(index + 1, places.length) }} / {{ places.length }}</span>
    </div>
    <div class="portal-approval-fields">
      <label v-if="place?.field.type === 'signature'">
        <span>Signature</span>
        <input
          v-model.trim="signature"
          :style="{ fontSize: signature.length > 28 ? '1rem' : signature.length > 16 ? '1.2rem' : null }"
          :disabled="busy || locked"
          type="text"
          autocomplete="off"
          required
          maxlength="160"
          class="base-input w-full"
          @keydown.enter.prevent
        >
      </label>
      <label v-else>
        <span>Initials</span>
        <input
          v-model.trim="initials"
          :disabled="busy || locked"
          type="text"
          autocomplete="off"
          required
          maxlength="12"
          class="base-input w-full"
          @keydown.enter.prevent
        >
      </label>
    </div>
    <p class="portal-consent">
      I accept these terms and the
      <a
        class="underline"
        href="https://split-llc.com/esign-disclosure"
        target="_blank"
        rel="noopener"
      >electronic signature disclosure</a>.
      <template v-if="staged"> SMS verification finalizes your signatures.</template>
    </p>
    <div
      v-if="error"
      class="text-error my-2"
      role="alert"
    >
      {{ error }}
    </div>
    <button
      id="submit_form_button"
      type="button"
      class="base-button w-full flex justify-center submit-form-button"
      :disabled="busy || !place || !signature || (initialCount > 0 && !initials)"
      @click="mark"
    >
      {{ busy ? 'Signing…' : !place ? 'Waiting for verification' : place.field.type === 'signature' ? 'Sign here' : 'Initial here' }}
    </button>
  </section>
</template>

<script>
import { cropCanvasAndExportToPNG } from './crop_canvas'
import { portalInitials, portalPlaces, portalReviewLabel } from './portal_signing_text.mjs'
import { withSafeFetchOptions } from '../lib/safe_fetch_options'

// Typed marks are rendered locally, only after the signer accepts this document.
// Never reuse attachments across submitters, submissions, or browser sessions.
async function drawMark (type, text) {
  const signature = type === 'signature'
  const canvas = document.createElement('canvas')
  canvas.width = signature ? 2400 : 840
  canvas.height = 384
  const ctx = canvas.getContext('2d')
  const family = signature ? '"Dancing Script", cursive' : 'Arial, sans-serif'
  if (signature && document.fonts) await document.fonts.ready
  for (let size = 160; size >= 24; size -= 2) {
    ctx.font = 'italic ' + size + 'px ' + family
    const metrics = ctx.measureText(text)
    if (metrics.width > canvas.width - 100 || metrics.actualBoundingBoxRight + metrics.actualBoundingBoxLeft > canvas.width - 80) continue

    ctx.fillText(text, 40 + metrics.actualBoundingBoxLeft, 230)
    return cropCanvasAndExportToPNG(canvas, { errorOnTooSmall: true })
  }
  throw new Error('Signature does not fit')
}

export default {
  name: 'PortalApproval',
  inject: ['baseUrl'],
  props: {
    staged: Boolean,
    actions: { type: Array, required: true },
    submitter: { type: Object, required: true },
    complete: { type: Function, required: true }
  },
  emits: ['review', 'busy', 'focus-area'],
  data () {
    const name = this.submitter.name.trim()
    return {
      index: 0,
      committed: false,
      signature: name,
      initials: portalInitials(name),
      busy: false,
      error: ''
    }
  },
  beforeUnmount () {
    window.removeEventListener('message', this.receive)
  },
  mounted () {
    if (this.staged) {
      window.addEventListener('message', this.receive)
      this.notify('ready')
    } else this.focusPlace()
    if (typeof FontFace === 'undefined') return
    const face = new FontFace('Dancing Script', 'url(' + this.baseUrl + '/fonts/DancingScript-Regular.otf) format("opentype")')
    document.fonts.add(face)
    face.load().catch(() => document.fonts.delete(face))
  },
  computed: {
    places () {
      return portalPlaces(this.actions)
    },
    place () {
      return this.places[this.index]
    },
    label () {
      return this.place ? portalReviewLabel(this.place.field) : 'All marks selected'
    },
    locked () {
      return this.places.slice(0, this.index).some(p => p.field.type === this.place?.field.type)
    },
    initialCount () {
      return this.count('initials')
    }
  },
  methods: {
    count (type) {
      return this.actions.filter(f => f.type === type).reduce((n, f) => n + (f.areas?.length || 1), 0)
    },
    notify (state) {
      if (this.staged) window.parent.postMessage({ type: 'split:review', state }, window.location.origin)
    },
    receive (event) {
      if (event.origin !== window.location.origin || event.source !== window.parent || window.parent === window) return
      if (event.data?.type === 'split:focus') this.focusPlace()
      if (event.data?.type === 'split:commit' && !this.place && !this.committed) this.approve()
    },
    focusPlace () {
      if (this.place) this.$emit('focus-area', this.place.area)
    },
    mark () {
      if (this.busy || !this.place) return
      this.index++
      if (this.place) this.focusPlace()
      else if (this.staged) this.notify('staged')
      else this.approve()
    },
    async upload (type, value) {
      const file = await drawMark(type, value)
      const data = new FormData()
      data.append('file', file, type + '.png')
      data.append('submitter_slug', this.submitter.slug)
      data.append('name', 'attachments')
      data.append('type', type)
      data.append('remember_signature', 'false')
      const response = await fetch(this.baseUrl + '/api/attachments', withSafeFetchOptions({ method: 'POST', body: data }))
      if (!response.ok || response.redirected) throw new Error('Unable to upload mark')
      const attachment = await response.json()
      if (!attachment.uuid) throw new Error('Missing mark')
      return attachment.uuid
    },
    async approve () {
      if (this.busy || !this.signature || (this.initialCount && !this.initials)) return

      this.busy = true
      this.error = ''
      this.$emit('busy', true)
      try {
        const actions = [...this.actions]
        const [signature, initials] = await Promise.all([
          this.upload('signature', this.signature),
          this.initialCount ? this.upload('initials', this.initials) : null
        ])
        await this.complete(actions, { signature, initials })
        this.committed = true
        this.notify('completed')
      } catch {
        this.notify('error')
        if (!this.staged) this.index = 0
        this.error = 'Signing could not be confirmed. Refresh this agreement to check its status before trying again.'
      } finally {
        this.busy = false
        this.$emit('busy', false)
      }
    }
  }
}
</script>

<style scoped>
.portal-approval { text-align: left; padding: .25rem 0; }
.portal-approval-heading, .portal-approval-fields { display: flex; align-items: center; justify-content: space-between; gap: .75rem; }
.portal-approval-heading { font-size: 1rem; line-height: 1.35; }
.portal-approval-heading button { font-size: .85rem; text-underline-offset: 3px; }
.portal-approval-fields { margin: .65rem 0; }
.portal-approval-fields label { min-width: 0; flex: 1; font-size: .83rem; }
.portal-approval-fields label + label { flex: 0 0 22%; }
.portal-approval-fields input { margin-top: .2rem; height: 3rem; font-size: 1.1rem; font-style: italic; }
.portal-approval-fields label:has(input[maxlength="160"]) input { font: italic 1.55rem "Dancing Script", cursive; }
.portal-consent { font-size: .82rem; line-height: 1.4; margin-bottom: .75rem; }
</style>
