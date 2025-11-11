;; Vision Claims Processor Smart Contract
;; Process vision insurance claims, verify coverage benefits, calculate frame allowances, manage upgrades, and coordinate reimbursements

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-insufficient-coverage (err u104))
(define-constant err-expired-policy (err u105))
(define-constant err-unauthorized (err u106))
(define-constant err-claim-already-processed (err u107))
(define-constant err-invalid-status (err u108))

(define-constant status-submitted "SUBMITTED")
(define-constant status-processing "PROCESSING")
(define-constant status-approved "APPROVED")
(define-constant status-denied "DENIED")
(define-constant status-paid "PAID")

;; Data Variables
(define-data-var next-policy-id uint u1)
(define-data-var next-claim-id uint u1)
(define-data-var next-provider-id uint u1)

;; Data Maps
(define-map policies
  uint
  {
    policy-holder: principal,
    policy-number: (string-ascii 50),
    frame-allowance: uint,
    lens-allowance: uint,
    exam-coverage: uint,
    effective-date: uint,
    expiration-date: uint,
    is-active: bool,
    remaining-frame-allowance: uint,
    remaining-lens-allowance: uint
  }
)

(define-map policy-holder-lookup
  principal
  uint
)

(define-map claims
  uint
  {
    claim-id: uint,
    policy-id: uint,
    provider-id: uint,
    patient: principal,
    service-date: uint,
    frame-charge: uint,
    lens-charge: uint,
    upgrade-charge: uint,
    exam-charge: uint,
    total-charge: uint,
    covered-amount: uint,
    patient-responsibility: uint,
    status: (string-ascii 20),
    submitted-at: uint,
    processed-at: (optional uint)
  }
)

(define-map providers
  uint
  {
    provider-principal: principal,
    provider-name: (string-utf8 100),
    npi-number: (string-ascii 20),
    is-in-network: bool,
    is-active: bool
  }
)

(define-map provider-lookup
  principal
  uint
)

(define-map reimbursements
  uint
  {
    claim-id: uint,
    provider-id: uint,
    reimbursement-amount: uint,
    paid-at: uint,
    payment-method: (string-ascii 20)
  }
)

;; Read-only functions

(define-read-only (get-policy (policy-id uint))
  (map-get? policies policy-id)
)

(define-read-only (get-policy-by-holder (holder principal))
  (match (map-get? policy-holder-lookup holder)
    policy-id (map-get? policies policy-id)
    none
  )
)

(define-read-only (get-claim (claim-id uint))
  (map-get? claims claim-id)
)

(define-read-only (get-provider (provider-id uint))
  (map-get? providers provider-id)
)

(define-read-only (get-provider-by-principal (provider principal))
  (match (map-get? provider-lookup provider)
    provider-id (map-get? providers provider-id)
    none
  )
)

(define-read-only (get-remaining-frame-allowance (policy-id uint))
  (match (map-get? policies policy-id)
    policy (ok (get remaining-frame-allowance policy))
    err-not-found
  )
)

(define-read-only (calculate-coverage 
  (policy-id uint)
  (frame-charge uint)
  (lens-charge uint)
  (upgrade-charge uint))
  (match (map-get? policies policy-id)
    policy
      (let (
        (frame-covered (if (<= frame-charge (get remaining-frame-allowance policy))
                          frame-charge
                          (get remaining-frame-allowance policy)))
        (lens-covered (if (<= lens-charge (get remaining-lens-allowance policy))
                         lens-charge
                         (get remaining-lens-allowance policy)))
        (total-covered (+ frame-covered lens-covered))
        (patient-pays (+ (- frame-charge frame-covered)
                        (- lens-charge lens-covered)
                        upgrade-charge))
      )
        (ok {
          frame-covered: frame-covered,
          lens-covered: lens-covered,
          total-covered: total-covered,
          patient-responsibility: patient-pays
        })
      )
    err-not-found
  )
)

;; Private functions

(define-private (is-policy-active (policy-id uint) (current-block uint))
  (match (map-get? policies policy-id)
    policy
      (and
        (get is-active policy)
        (>= current-block (get effective-date policy))
        (<= current-block (get expiration-date policy))
      )
    false
  )
)

;; Public functions

(define-public (create-policy
  (holder principal)
  (policy-number (string-ascii 50))
  (frame-allowance uint)
  (lens-allowance uint)
  (exam-coverage uint)
  (effective-date uint)
  (expiration-date uint))
  (let ((policy-id (var-get next-policy-id)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? policy-holder-lookup holder)) err-already-exists)
    (map-set policies policy-id {
      policy-holder: holder,
      policy-number: policy-number,
      frame-allowance: frame-allowance,
      lens-allowance: lens-allowance,
      exam-coverage: exam-coverage,
      effective-date: effective-date,
      expiration-date: expiration-date,
      is-active: true,
      remaining-frame-allowance: frame-allowance,
      remaining-lens-allowance: lens-allowance
    })
    (map-set policy-holder-lookup holder policy-id)
    (var-set next-policy-id (+ policy-id u1))
    (ok policy-id)
  )
)

(define-public (register-provider
  (provider principal)
  (provider-name (string-utf8 100))
  (npi-number (string-ascii 20))
  (in-network bool))
  (let ((provider-id (var-get next-provider-id)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? provider-lookup provider)) err-already-exists)
    (map-set providers provider-id {
      provider-principal: provider,
      provider-name: provider-name,
      npi-number: npi-number,
      is-in-network: in-network,
      is-active: true
    })
    (map-set provider-lookup provider provider-id)
    (var-set next-provider-id (+ provider-id u1))
    (ok provider-id)
  )
)

(define-public (submit-claim
  (policy-id uint)
  (provider-id uint)
  (service-date uint)
  (frame-charge uint)
  (lens-charge uint)
  (upgrade-charge uint)
  (exam-charge uint))
  (let (
    (claim-id (var-get next-claim-id))
    (policy (unwrap! (map-get? policies policy-id) err-not-found))
    (provider (unwrap! (map-get? providers provider-id) err-not-found))
    (total-charge (+ frame-charge lens-charge upgrade-charge exam-charge))
  )
    ;; Verify provider is authorized
    (asserts! (is-eq tx-sender (get provider-principal provider)) err-unauthorized)
    
    ;; Verify policy is active
    (asserts! (is-policy-active policy-id block-height) err-expired-policy)
    
    ;; Calculate coverage
    (let (
      (coverage (unwrap! (calculate-coverage policy-id frame-charge lens-charge upgrade-charge) err-invalid-amount))
      (covered-amount (get total-covered coverage))
      (patient-responsibility (+ (get patient-responsibility coverage) exam-charge))
    )
      ;; Create claim
      (map-set claims claim-id {
        claim-id: claim-id,
        policy-id: policy-id,
        provider-id: provider-id,
        patient: (get policy-holder policy),
        service-date: service-date,
        frame-charge: frame-charge,
        lens-charge: lens-charge,
        upgrade-charge: upgrade-charge,
        exam-charge: exam-charge,
        total-charge: total-charge,
        covered-amount: covered-amount,
        patient-responsibility: patient-responsibility,
        status: status-submitted,
        submitted-at: block-height,
        processed-at: none
      })
      
      (var-set next-claim-id (+ claim-id u1))
      (ok claim-id)
    )
  )
)

(define-public (process-claim (claim-id uint) (approve bool))
  (let ((claim (unwrap! (map-get? claims claim-id) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status claim) status-submitted) err-claim-already-processed)
    
    (if approve
      (begin
        ;; Update claim status to approved
        (map-set claims claim-id
          (merge claim {
            status: status-approved,
            processed-at: (some block-height)
          })
        )
        
        ;; Update policy allowances
        (let (
          (policy (unwrap! (map-get? policies (get policy-id claim)) err-not-found))
          (frame-covered (if (<= (get frame-charge claim) (get remaining-frame-allowance policy))
                            (get frame-charge claim)
                            (get remaining-frame-allowance policy)))
          (lens-covered (if (<= (get lens-charge claim) (get remaining-lens-allowance policy))
                           (get lens-charge claim)
                           (get remaining-lens-allowance policy)))
        )
          (map-set policies (get policy-id claim)
            (merge policy {
              remaining-frame-allowance: (- (get remaining-frame-allowance policy) frame-covered),
              remaining-lens-allowance: (- (get remaining-lens-allowance policy) lens-covered)
            })
          )
        )
        (ok true)
      )
      (begin
        ;; Update claim status to denied
        (map-set claims claim-id
          (merge claim {
            status: status-denied,
            processed-at: (some block-height)
          })
        )
        (ok false)
      )
    )
  )
)

(define-public (record-reimbursement
  (claim-id uint)
  (reimbursement-amount uint)
  (payment-method (string-ascii 20)))
  (let ((claim (unwrap! (map-get? claims claim-id) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status claim) status-approved) err-invalid-status)
    
    ;; Record reimbursement
    (map-set reimbursements claim-id {
      claim-id: claim-id,
      provider-id: (get provider-id claim),
      reimbursement-amount: reimbursement-amount,
      paid-at: block-height,
      payment-method: payment-method
    })
    
    ;; Update claim status to paid
    (map-set claims claim-id
      (merge claim { status: status-paid })
    )
    
    (ok true)
  )
)

(define-public (update-policy-status (policy-id uint) (active bool))
  (let ((policy (unwrap! (map-get? policies policy-id) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set policies policy-id (merge policy { is-active: active }))
    (ok true)
  )
)

