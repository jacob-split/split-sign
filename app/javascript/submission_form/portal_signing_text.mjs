// Display labels only. Keep the original keys for field mapping and audit.
const reviewLabels = new Map(Object.entries({
  mpa_hardware_signature: 'Equipment signature',
  mpa_hardware_initials: 'Equipment initials',
  mpa_acceptance_signature: 'Application signature',
  mpa_personal_guaranty_signature: 'Personal guaranty signature',
  mla_lessee_signature: 'Lessee signature',
  mla_guaranty_signature: 'Lease guaranty signature',
  installation_lessee_signature: 'Installation signature',
  merchant_owner1_signature: 'Owner signature',
  guaranty_owner1_signature: 'Personal guaranty signature',
  lease_applicant_signature: 'Lease application signature',
  lease_owner_signature: 'Lease signature',
  lease_guarantor1_signature: 'Guarantor signature',
  lease_acceptance_signature: 'Acceptance signature',
  da_signature: 'Delivery and acceptance signature',
  state_disclosure_signature: 'Disclosure signature',
  'Merchant Authorized Signer Esign': 'Merchant signature',
  'Merchant Authorized Signer Esign PG': 'Personal guarantee signature',
  'Merchant Authorized Signer Esign BD': 'Bank disclosure signature'
}))

export function portalReviewLabel (field) {
  if (!field || !['signature', 'initials'].includes(field.type)) return ''
  const name = field.name?.trim() || ''
  const page = /^lease_initial_page_(\d+)$/.exec(name)
  if (page) return `Lease initials · Page ${page[1]}`
  if (reviewLabels.has(name)) return reviewLabels.get(name)
  // Keep descriptive labels on newly added templates. Never present a UUID or
  // an imported machine key to a signer.
  const label = field.title?.trim() || name
  if (label && !/[_{}<>]|[0-9a-f]{8}-[0-9a-f]{4}-/i.test(label) && !/^[a-z]+[A-Z]/.test(label)) return label
  return field.type === 'signature' ? 'Signature' : 'Initials'
}

export function portalInitials (name) {
  const parts = name.trim().split(/\s+/).filter(Boolean)
  const words = parts.length > 1 ? [parts[0], parts[parts.length - 1]] : parts
  return words.map(part => Array.from(part)[0]).join('').toUpperCase()
}

// A single DocuSeal field may appear more than once. Each printed mark needs
// its own deliberate click, even when the completed values use one attachment.
export function portalPlaces (actions) {
  const order = new Map()
  return actions.flatMap(field => field.areas.map(area => {
    if (!order.has(area.attachment_uuid)) order.set(area.attachment_uuid, order.size)
    return { field, area }
  })).sort((a, b) => order.get(a.area.attachment_uuid) - order.get(b.area.attachment_uuid) ||
    a.area.page - b.area.page || a.area.y - b.area.y || a.area.x - b.area.x)
}
