import assert from 'node:assert/strict'
import test from 'node:test'
import { portalInitials, portalReviewLabel } from '../app/javascript/submission_form/portal_signing_text.mjs'

test('optional review explains each signature without changing the master field', () => {
  for (const [name, expected] of [
    ['lease_applicant_signature', 'Lease application signature'],
    ['lease_guarantor1_signature', 'Guarantor signature'],
    ['Merchant Authorized Signer Esign PG', 'Personal guarantee signature'],
    ['mpa_personal_guaranty_signature', 'Personal guaranty signature'],
    ['state_disclosure_signature', 'Disclosure signature'],
    ['Merchant signature for addendum', 'Merchant signature for addendum'],
    ['supplier_internal_signer_2', 'Signature'],
    ['16cc8188-541c-4348-9939-415921961767', 'Signature']
  ]) {
    const field = Object.freeze({ type: 'signature', name })
    assert.equal(portalReviewLabel(field), expected)
    assert.equal(field.name, name)
  }
  assert.equal(portalReviewLabel({ name: 'lease_initial_page_4', type: 'initials' }), 'Lease initials · Page 4')
  assert.equal(portalReviewLabel({ type: 'initials' }), 'Initials')
  assert.equal(portalReviewLabel({ type: 'text', name: 'bank' }), '')
  assert.equal(portalReviewLabel(null), '')
})

test('one-click and individual review use the same first and last initials', () => {
  assert.equal(portalInitials('  Ana R  James   '), 'AJ')
  assert.equal(portalInitials('étienne'), 'É')
  assert.equal(portalInitials(''), '')
})
