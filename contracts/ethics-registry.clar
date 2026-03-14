;; EthicAI - AI Ethics Registry Smart Contract
;; A comprehensive system for certifying AI models based on ethical compliance standards

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_NOT_FOUND (err u404))
(define-constant ERR_ALREADY_EXISTS (err u409))
(define-constant ERR_INVALID_STATUS (err u400))
(define-constant ERR_CERTIFICATION_EXPIRED (err u410))
(define-constant ERR_INSUFFICIENT_PERMISSIONS (err u403))

;; Certification Status Constants
(define-constant STATUS_PENDING u0)
(define-constant STATUS_IN_REVIEW u1)
(define-constant STATUS_CERTIFIED u2)
(define-constant STATUS_REJECTED u3)
(define-constant STATUS_EXPIRED u4)
(define-constant STATUS_REVOKED u5)

;; Data Variables
(define-data-var next-model-id uint u1)
(define-data-var next-cert-id uint u1)
(define-data-var registry-admin principal tx-sender)
(define-data-var total-models uint u0)
(define-data-var total-certifications uint u0)

;; AI Model Registry
(define-map ai-models
  { model-id: uint }
  {
    name: (string-ascii 64),
    developer: principal,
    description: (string-ascii 256),
    model-type: (string-ascii 32),
    version: (string-ascii 16),
    registered-at: uint,
    last-updated: uint,
    certification-status: uint,
    active: bool
  }
)

;; Certification Records
(define-map certifications
  { cert-id: uint }
  {
    model-id: uint,
    applicant: principal,
    evaluator: (optional principal),
    application-date: uint,
    evaluation-date: (optional uint),
    certification-date: (optional uint),
    expiry-date: (optional uint),
    status: uint,
    compliance-score: (optional uint),
    evaluation-notes: (optional (string-ascii 512)),
    certification-level: (optional (string-ascii 16))
  }
)

;; Certified Evaluators
(define-map evaluators
  { evaluator: principal }
  {
    name: (string-ascii 64),
    credentials: (string-ascii 128),
    specialization: (string-ascii 64),
    certified-at: uint,
    active: bool,
    evaluations-completed: uint,
    average-score: uint
  }
)

;; Compliance Standards
(define-map compliance-standards
  { standard-id: uint }
  {
    name: (string-ascii 32),
    description: (string-ascii 256),
    minimum-score: uint,
    active: bool,
    created-at: uint
  }
)

;; Model-to-Certification mapping for quick lookup
(define-map model-certifications
  { model-id: uint }
  { cert-id: uint }
)

;; Public Functions

;; Register a new AI model
(define-public (register-model (name (string-ascii 64)) 
                              (description (string-ascii 256))
                              (model-type (string-ascii 32))
                              (version (string-ascii 16)))
  (let ((model-id (var-get next-model-id)))
    (asserts! (> (len name) u0) (err u400))
    (asserts! (> (len description) u0) (err u400))
    (map-set ai-models
      { model-id: model-id }
      {
        name: name,
        developer: tx-sender,
        description: description,
        model-type: model-type,
        version: version,
        registered-at: stacks-block-height,
        last-updated: stacks-block-height,
        certification-status: STATUS_PENDING,
        active: true
      }
    )
    (var-set next-model-id (+ model-id u1))
    (var-set total-models (+ (var-get total-models) u1))
    (ok model-id)
  )
)

;; Apply for certification
(define-public (apply-for-certification (model-id uint))
  (let ((cert-id (var-get next-cert-id))
        (model (unwrap! (map-get? ai-models { model-id: model-id }) ERR_NOT_FOUND)))
    (asserts! (is-eq (get developer model) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (get active model) ERR_INVALID_STATUS)
    (map-set certifications
      { cert-id: cert-id }
      {
        model-id: model-id,
        applicant: tx-sender,
        evaluator: none,
        application-date: stacks-block-height,
        evaluation-date: none,
        certification-date: none,
        expiry-date: none,
        status: STATUS_PENDING,
        compliance-score: none,
        evaluation-notes: none,
        certification-level: none
      }
    )
    (map-set model-certifications { model-id: model-id } { cert-id: cert-id })
    (map-set ai-models
      { model-id: model-id }
      (merge model { certification-status: STATUS_PENDING, last-updated: stacks-block-height })
    )
    (var-set next-cert-id (+ cert-id u1))
    (var-set total-certifications (+ (var-get total-certifications) u1))
    (ok cert-id)
  )
)

;; Assign evaluator to certification (admin only)
(define-public (assign-evaluator (cert-id uint) (evaluator-principal principal))
  (let ((cert (unwrap! (map-get? certifications { cert-id: cert-id }) ERR_NOT_FOUND))
        (evaluator-info (unwrap! (map-get? evaluators { evaluator: evaluator-principal }) ERR_NOT_FOUND)))
    (asserts! (is-eq tx-sender (var-get registry-admin)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status cert) STATUS_PENDING) ERR_INVALID_STATUS)
    (asserts! (get active evaluator-info) ERR_INVALID_STATUS)
    (map-set certifications
      { cert-id: cert-id }
      (merge cert {
        evaluator: (some evaluator-principal),
        status: STATUS_IN_REVIEW
      })
    )
    (let ((model-id (get model-id cert))
          (model (unwrap! (map-get? ai-models { model-id: model-id }) ERR_NOT_FOUND)))
      (map-set ai-models
        { model-id: model-id }
        (merge model { certification-status: STATUS_IN_REVIEW, last-updated: stacks-block-height })
      )
    )
    (ok true)
  )
)

;; Submit evaluation (evaluator only)
(define-public (submit-evaluation (cert-id uint)
                                 (compliance-score uint)
                                 (evaluation-notes (string-ascii 512))
                                 (certification-level (string-ascii 16)))
  (let ((cert (unwrap! (map-get? certifications { cert-id: cert-id }) ERR_NOT_FOUND)))
    (asserts! (is-some (get evaluator cert)) ERR_INVALID_STATUS)
    (asserts! (is-eq tx-sender (unwrap-panic (get evaluator cert))) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status cert) STATUS_IN_REVIEW) ERR_INVALID_STATUS)
    (asserts! (and (>= compliance-score u0) (<= compliance-score u100)) (err u400))
    (let ((new-status (if (>= compliance-score u70) STATUS_CERTIFIED STATUS_REJECTED))
          (cert-date (if (>= compliance-score u70) (some stacks-block-height) none))
          (expiry-date (if (>= compliance-score u70) (some (+ stacks-block-height u52560)) none)))
      (map-set certifications
        { cert-id: cert-id }
        (merge cert {
          evaluation-date: (some stacks-block-height),
          certification-date: cert-date,
          expiry-date: expiry-date,
          status: new-status,
          compliance-score: (some compliance-score),
          evaluation-notes: (some evaluation-notes),
          certification-level: (if (>= compliance-score u70) (some certification-level) none)
        })
      )
      (let ((model-id (get model-id cert))
            (model (unwrap! (map-get? ai-models { model-id: model-id }) ERR_NOT_FOUND)))
        (map-set ai-models
          { model-id: model-id }
          (merge model { certification-status: new-status, last-updated: stacks-block-height })
        )
      )
      ;; Update evaluator stats
      (let ((evaluator-principal (unwrap-panic (get evaluator cert)))
            (evaluator-info (unwrap! (map-get? evaluators { evaluator: evaluator-principal }) ERR_NOT_FOUND)))
        (let ((completed (get evaluations-completed evaluator-info))
              (current-avg (get average-score evaluator-info))
              (new-completed (+ completed u1))
              (new-avg (/ (+ (* current-avg completed) compliance-score) new-completed)))
          (map-set evaluators
            { evaluator: evaluator-principal }
            (merge evaluator-info {
              evaluations-completed: new-completed,
              average-score: new-avg
            })
          )
        )
      )
      (ok new-status)
    )
  )
)

;; Add new evaluator (admin only)
(define-public (add-evaluator (evaluator-principal principal)
                             (name (string-ascii 64))
                             (credentials (string-ascii 128))
                             (specialization (string-ascii 64)))
  (begin
    (asserts! (is-eq tx-sender (var-get registry-admin)) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? evaluators { evaluator: evaluator-principal })) ERR_ALREADY_EXISTS)
    (map-set evaluators
      { evaluator: evaluator-principal }
      {
        name: name,
        credentials: credentials,
        specialization: specialization,
        certified-at: stacks-block-height,
        active: true,
        evaluations-completed: u0,
        average-score: u0
      }
    )
    (ok true)
  )
)

;; Revoke certification (admin only)
(define-public (revoke-certification (cert-id uint) (reason (string-ascii 256)))
  (let ((cert (unwrap! (map-get? certifications { cert-id: cert-id }) ERR_NOT_FOUND)))
    (asserts! (is-eq tx-sender (var-get registry-admin)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status cert) STATUS_CERTIFIED) ERR_INVALID_STATUS)
    (map-set certifications
      { cert-id: cert-id }
      (merge cert {
        status: STATUS_REVOKED,
        evaluation-notes: (some reason)
      })
    )
    (let ((model-id (get model-id cert))
          (model (unwrap! (map-get? ai-models { model-id: model-id }) ERR_NOT_FOUND)))
      (map-set ai-models
        { model-id: model-id }
        (merge model { certification-status: STATUS_REVOKED, last-updated: stacks-block-height })
      )
    )
    (ok true)
  )
)

;; Read-only functions

;; Get model information
(define-read-only (get-model-info (model-id uint))
  (map-get? ai-models { model-id: model-id })
)

;; Get certification status
(define-read-only (get-certification-status (model-id uint))
  (match (map-get? model-certifications { model-id: model-id })
    cert-mapping (map-get? certifications { cert-id: (get cert-id cert-mapping) })
    none
  )
)

;; Check if model is certified
(define-read-only (is-certified (model-id uint))
  (match (get-certification-status model-id)
    cert-info (and (is-eq (get status cert-info) STATUS_CERTIFIED)
                   (match (get expiry-date cert-info)
                     expiry (> expiry stacks-block-height)
                     true))
    false
  )
)

;; Get evaluator information
(define-read-only (get-evaluator-info (evaluator-principal principal))
  (map-get? evaluators { evaluator: evaluator-principal })
)

;; Get certification details by cert-id
(define-read-only (get-certification-details (cert-id uint))
  (map-get? certifications { cert-id: cert-id })
)

;; Get total number of models
(define-read-only (get-total-models)
  (var-get total-models)
)

;; Get total number of certifications
(define-read-only (get-total-certifications)
  (var-get total-certifications)
)

;; Verify certification by providing model-id and expected status
(define-read-only (verify-certification (model-id uint))
  (let ((model (map-get? ai-models { model-id: model-id })))
    (match model
      model-info {
        exists: true,
        certified: (is-certified model-id),
        status: (get certification-status model-info),
        developer: (get developer model-info),
        name: (get name model-info)
      }
      { exists: false, certified: false, status: u404, developer: tx-sender, name: "" }
    )
  )
)

;; Check if address is admin
(define-read-only (is-admin (address principal))
  (is-eq address (var-get registry-admin))
)

;; Get registry statistics
(define-read-only (get-registry-stats)
  {
    total-models: (var-get total-models),
    total-certifications: (var-get total-certifications),
    next-model-id: (var-get next-model-id),
    next-cert-id: (var-get next-cert-id),
    registry-admin: (var-get registry-admin)
  }
)
