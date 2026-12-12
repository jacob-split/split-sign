<template>
  <section
    aria-label="Sign this agreement"
    class="portal-approval"
  >
    <div class="portal-approval-heading">
      <strong>Sign this agreement</strong>
      <button
        type="button"
        class="underline"
        :disabled="busy"
        @click="$emit('review')"
      >
        {{ actions.length > 1 ? 'Review each signature' : 'Review signature' }}
      </button>
    </div>
    <div class="portal-approval-fields">
      <label>
        <span>Signature</span>
        <input
          v-model.trim="signature"
          :style="{ fontSize: signature.length > 28 ? '1rem' : signature.length > 16 ? '1.2rem' : null }"
          :disabled="busy"
          type="text"
          autocomplete="off"
          required
          maxlength="160"
          class="base-input w-full"
          @keydown.enter.prevent
        >
      </label>
      <label v-if="initialCount">
        <span>Initials</span>
        <input
          v-model.trim="initials"
          :disabled="busy"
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
      Apply my signature in {{ places(signatureCount) }}<template v-if="initialCount">
        and my initials in {{ places(initialCount) }}
      </template>.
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
      :disabled="busy || !signature || (initialCount > 0 && !initials)"
      @click="approve"
    >
      {{ busy ? 'Signing…' : 'Sign and complete' }}
    </button>
  </section>
</template>

<script>
import { cropCanvasAndExportToPNG } from './crop_canvas'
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
    actions: { type: Array, required: true },
    submitter: { type: Object, required: true },
    complete: { type: Function, required: true }
  },
  emits: ['review', 'busy'],
  data () {
    const name = this.submitter.name.trim()
    const parts = name.split(/\s+/)
    return {
      signature: name,
      initials: [parts[0], ...(parts.length > 1 ? [parts[parts.length - 1]] : [])].map(p => Array.from(p)[0]).join('').toUpperCase(),
      busy: false,
      error: ''
    }
  },
  mounted () {
    if (typeof FontFace === 'undefined') return
    const face = new FontFace('Dancing Script', 'url(' + this.baseUrl + '/fonts/DancingScript-Regular.otf) format("opentype")')
    document.fonts.add(face)
    face.load().catch(() => document.fonts.delete(face))
  },
  computed: {
    signatureCount () {
      return this.count('signature')
    },
    initialCount () {
      return this.count('initials')
    }
  },
  methods: {
    count (type) {
      return this.actions.filter(f => f.type === type).reduce((n, f) => n + (f.areas?.length || 1), 0)
    },
    places (n) {
      return n + (n === 1 ? ' place' : ' places')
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
        const signature = await this.upload('signature', this.signature)
        const initials = this.initialCount ? await this.upload('initials', this.initials) : null
        await this.complete(actions, { signature, initials })
      } catch {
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
.portal-approval-fields label:first-child input { font: italic 1.55rem "Dancing Script", cursive; }
.portal-consent { font-size: .82rem; line-height: 1.4; margin-bottom: .75rem; }
</style>
