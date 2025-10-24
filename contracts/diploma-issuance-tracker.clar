;; Diploma Issuance Tracker Contract
;; Manages educational credentials with institution verification and fraud prevention

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-institution (err u104))
(define-constant err-credential-revoked (err u105))
(define-constant err-invalid-credential-type (err u106))

;; Data Variables
(define-data-var credential-nonce uint u0)
(define-data-var institution-nonce uint u0)

;; Data Maps

;; Institution Registry
(define-map institutions
  { institution-id: uint }
  {
    name: (string-ascii 100),
    admin: principal,
    accreditation-number: (string-ascii 50),
    verified: bool,
    active: bool,
    registered-at: uint
  }
)

;; Institution Admin Authorization
(define-map authorized-issuers
  { institution-id: uint, issuer: principal }
  { authorized: bool, authorized-at: uint }
)

;; Credentials Storage
(define-map credentials
  { credential-id: uint }
  {
    student: principal,
    institution-id: uint,
    credential-type: (string-ascii 50),
    degree-title: (string-ascii 100),
    field-of-study: (string-ascii 100),
    issue-date: uint,
    completion-date: uint,
    metadata-uri: (string-ascii 256),
    revoked: bool,
    revocation-reason: (optional (string-ascii 200))
  }
)

;; Student Credential Index
(define-map student-credentials
  { student: principal, index: uint }
  { credential-id: uint }
)

(define-map student-credential-count
  { student: principal }
  { count: uint }
)

;; Institution Credential Count
(define-map institution-stats
  { institution-id: uint }
  { issued-count: uint, revoked-count: uint }
)

;; Verification Log
(define-map verification-log
  { credential-id: uint, verifier: principal, timestamp: uint }
  { verified: bool }
)

;; Alumni Network
(define-map alumni-network
  { institution-id: uint, alumni: principal }
  { active: bool, graduation-year: uint }
)

;; Read-Only Functions

(define-read-only (get-credential (credential-id uint))
  (map-get? credentials { credential-id: credential-id })
)

(define-read-only (get-institution (institution-id uint))
  (map-get? institutions { institution-id: institution-id })
)

(define-read-only (is-authorized-issuer (institution-id uint) (issuer principal))
  (default-to false
    (get authorized (map-get? authorized-issuers 
      { institution-id: institution-id, issuer: issuer }))
  )
)

(define-read-only (get-student-credential-count (student principal))
  (default-to u0
    (get count (map-get? student-credential-count { student: student }))
  )
)

(define-read-only (get-student-credential-by-index (student principal) (index uint))
  (map-get? student-credentials { student: student, index: index })
)

(define-read-only (get-institution-stats (institution-id uint))
  (map-get? institution-stats { institution-id: institution-id })
)

(define-read-only (verify-credential-ownership (credential-id uint) (student principal))
  (match (get-credential credential-id)
    credential (ok (is-eq (get student credential) student))
    (err err-not-found)
  )
)

(define-read-only (is-credential-valid (credential-id uint))
  (match (get-credential credential-id)
    credential (ok (not (get revoked credential)))
    (err err-not-found)
  )
)

(define-read-only (get-alumni-status (institution-id uint) (alumni principal))
  (map-get? alumni-network { institution-id: institution-id, alumni: alumni })
)

;; Public Functions

;; Register New Institution
(define-public (register-institution 
  (name (string-ascii 100))
  (accreditation-number (string-ascii 50)))
  (let
    (
      (new-id (+ (var-get institution-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set institutions
      { institution-id: new-id }
      {
        name: name,
        admin: tx-sender,
        accreditation-number: accreditation-number,
        verified: true,
        active: true,
        registered-at: block-height
      }
    )
    (map-set institution-stats
      { institution-id: new-id }
      { issued-count: u0, revoked-count: u0 }
    )
    (var-set institution-nonce new-id)
    (ok new-id)
  )
)

;; Authorize Issuer for Institution
(define-public (authorize-issuer (institution-id uint) (issuer principal))
  (let
    (
      (institution (unwrap! (get-institution institution-id) err-not-found))
    )
    (asserts! (or 
      (is-eq tx-sender (get admin institution))
      (is-eq tx-sender contract-owner)
    ) err-unauthorized)
    (map-set authorized-issuers
      { institution-id: institution-id, issuer: issuer }
      { authorized: true, authorized-at: block-height }
    )
    (ok true)
  )
)

;; Issue Credential
(define-public (issue-credential
  (student principal)
  (credential-type (string-ascii 50))
  (degree-title (string-ascii 100))
  (field-of-study (string-ascii 100))
  (completion-date uint)
  (metadata-uri (string-ascii 256))
  (institution-id uint))
  (let
    (
      (new-id (+ (var-get credential-nonce) u1))
      (institution (unwrap! (get-institution institution-id) err-invalid-institution))
      (student-count (get-student-credential-count student))
      (current-stats (unwrap! (get-institution-stats institution-id) err-invalid-institution))
    )
    ;; Verify institution is active and verified
    (asserts! (get active institution) err-invalid-institution)
    (asserts! (get verified institution) err-invalid-institution)
    ;; Verify issuer is authorized
    (asserts! (is-authorized-issuer institution-id tx-sender) err-unauthorized)
    
    ;; Create credential
    (map-set credentials
      { credential-id: new-id }
      {
        student: student,
        institution-id: institution-id,
        credential-type: credential-type,
        degree-title: degree-title,
        field-of-study: field-of-study,
        issue-date: block-height,
        completion-date: completion-date,
        metadata-uri: metadata-uri,
        revoked: false,
        revocation-reason: none
      }
    )
    
    ;; Update student credential index
    (map-set student-credentials
      { student: student, index: student-count }
      { credential-id: new-id }
    )
    (map-set student-credential-count
      { student: student }
      { count: (+ student-count u1) }
    )
    
    ;; Update institution stats
    (map-set institution-stats
      { institution-id: institution-id }
      { 
        issued-count: (+ (get issued-count current-stats) u1),
        revoked-count: (get revoked-count current-stats)
      }
    )
    
    ;; Add to alumni network
    (map-set alumni-network
      { institution-id: institution-id, alumni: student }
      { active: true, graduation-year: completion-date }
    )
    
    (var-set credential-nonce new-id)
    (ok new-id)
  )
)

;; Revoke Credential
(define-public (revoke-credential 
  (credential-id uint) 
  (reason (string-ascii 200)))
  (let
    (
      (credential (unwrap! (get-credential credential-id) err-not-found))
      (institution (unwrap! (get-institution (get institution-id credential)) err-not-found))
      (current-stats (unwrap! (get-institution-stats (get institution-id credential)) err-not-found))
    )
    ;; Only institution admin or contract owner can revoke
    (asserts! (or
      (is-eq tx-sender (get admin institution))
      (is-eq tx-sender contract-owner)
    ) err-unauthorized)
    (asserts! (not (get revoked credential)) err-credential-revoked)
    
    ;; Revoke credential
    (map-set credentials
      { credential-id: credential-id }
      (merge credential {
        revoked: true,
        revocation-reason: (some reason)
      })
    )
    
    ;; Update institution stats
    (map-set institution-stats
      { institution-id: (get institution-id credential) }
      {
        issued-count: (get issued-count current-stats),
        revoked-count: (+ (get revoked-count current-stats) u1)
      }
    )
    
    (ok true)
  )
)

;; Verify Credential (for employers/verifiers)
(define-public (verify-credential (credential-id uint))
  (let
    (
      (credential (unwrap! (get-credential credential-id) err-not-found))
    )
    ;; Check if revoked first
    (asserts! (not (get revoked credential)) err-credential-revoked)
    
    ;; Log verification
    (map-set verification-log
      { credential-id: credential-id, verifier: tx-sender, timestamp: block-height }
      { verified: true }
    )
    
    ;; Return true on successful verification
    (ok true)
  )
)

;; Update Institution Status
(define-public (update-institution-status (institution-id uint) (active bool))
  (let
    (
      (institution (unwrap! (get-institution institution-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set institutions
      { institution-id: institution-id }
      (merge institution { active: active })
    )
    (ok true)
  )
)

;; Transfer Institution Admin
(define-public (transfer-institution-admin (institution-id uint) (new-admin principal))
  (let
    (
      (institution (unwrap! (get-institution institution-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get admin institution)) err-unauthorized)
    (map-set institutions
      { institution-id: institution-id }
      (merge institution { admin: new-admin })
    )
    (ok true)
  )
)
