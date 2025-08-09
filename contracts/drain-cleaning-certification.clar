;; Drain Cleaning Certification Contract
;; Manages licenses for sewer and drain cleaning companies

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-INVALID-CERTIFICATION (err u201))
(define-constant ERR-CERTIFICATION-EXPIRED (err u202))
(define-constant ERR-ALREADY-EXISTS (err u203))
(define-constant ERR-NOT-FOUND (err u204))
(define-constant ERR-INVALID-INPUT (err u205))
(define-constant ERR-INSUFFICIENT-EXPERIENCE (err u206))

;; Data Variables
(define-data-var next-cert-id uint u1)
(define-data-var certification-fee uint u500000) ;; 0.5 STX in microSTX

;; Data Maps
(define-map certifications
  { cert-id: uint }
  {
    technician: principal,
    company: principal,
    cert-type: (string-ascii 50),
    specialization: (string-ascii 100),
    issue-date: uint,
    expiry-date: uint,
    experience-years: uint,
    is-active: bool,
    training-hours: uint
  }
)

(define-map technician-certs
  { technician: principal }
  { cert-ids: (list 20 uint) }
)

(define-map company-technicians
  { company: principal }
  { technician-list: (list 50 principal) }
)

(define-map specialization-requirements
  { specialization: (string-ascii 100) }
  {
    min-experience: uint,
    min-training-hours: uint,
    requires-equipment-cert: bool,
    renewal-period-blocks: uint
  }
)

;; Initialize specialization requirements
(map-set specialization-requirements
  { specialization: "hydro-jetting" }
  {
    min-experience: u2,
    min-training-hours: u40,
    requires-equipment-cert: true,
    renewal-period-blocks: u52560 ;; ~1 year
  }
)

(map-set specialization-requirements
  { specialization: "camera-inspection" }
  {
    min-experience: u1,
    min-training-hours: u20,
    requires-equipment-cert: true,
    renewal-period-blocks: u52560
  }
)

(map-set specialization-requirements
  { specialization: "basic-drain-cleaning" }
  {
    min-experience: u0,
    min-training-hours: u16,
    requires-equipment-cert: false,
    renewal-period-blocks: u26280 ;; ~6 months
  }
)

;; Read-only functions
(define-read-only (get-certification (cert-id uint))
  (map-get? certifications { cert-id: cert-id })
)

(define-read-only (get-technician-certifications (technician principal))
  (map-get? technician-certs { technician: technician })
)

(define-read-only (get-company-technicians (company principal))
  (map-get? company-technicians { company: company })
)

(define-read-only (is-certification-valid (cert-id uint))
  (match (map-get? certifications { cert-id: cert-id })
    cert-data
    (and
      (get is-active cert-data)
      (> (get expiry-date cert-data) block-height)
    )
    false
  )
)

(define-read-only (get-specialization-requirements (specialization (string-ascii 100)))
  (map-get? specialization-requirements { specialization: specialization })
)

(define-read-only (check-technician-qualified
  (technician principal)
  (specialization (string-ascii 100))
)
  (match (get-technician-certifications technician)
    tech-certs
    (let
      (
        (cert-list (get cert-ids tech-certs))
        (requirements (unwrap! (get-specialization-requirements specialization) false))
      )
      (fold check-cert-specialization cert-list false)
    )
    false
  )
)

;; Private functions
(define-private (check-cert-specialization (cert-id uint) (found bool))
  (if found
    true
    (match (get-certification cert-id)
      cert-data
      (and
        (is-certification-valid cert-id)
        (is-eq (get specialization cert-data) "hydro-jetting") ;; Example check
      )
      false
    )
  )
)

;; Public functions
(define-public (issue-certification
  (technician principal)
  (company principal)
  (cert-type (string-ascii 50))
  (specialization (string-ascii 100))
  (experience-years uint)
  (training-hours uint)
)
  (let
    (
      (cert-id (var-get next-cert-id))
      (requirements (unwrap! (get-specialization-requirements specialization) ERR-NOT-FOUND))
      (current-height block-height)
      (expiry-date (+ current-height (get renewal-period-blocks requirements)))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (>= experience-years (get min-experience requirements)) ERR-INSUFFICIENT-EXPERIENCE)
    (asserts! (>= training-hours (get min-training-hours requirements)) ERR-INSUFFICIENT-EXPERIENCE)
    (asserts! (> (len cert-type) u0) ERR-INVALID-INPUT)

    ;; Create certification record
    (map-set certifications
      { cert-id: cert-id }
      {
        technician: technician,
        company: company,
        cert-type: cert-type,
        specialization: specialization,
        issue-date: current-height,
        expiry-date: expiry-date,
        experience-years: experience-years,
        is-active: true,
        training-hours: training-hours
      }
    )

    ;; Update technician certifications
    (match (map-get? technician-certs { technician: technician })
      existing-certs
      (map-set technician-certs
        { technician: technician }
        { cert-ids: (unwrap! (as-max-len? (append (get cert-ids existing-certs) cert-id) u20) ERR-INVALID-INPUT) }
      )
      (map-set technician-certs
        { technician: technician }
        { cert-ids: (list cert-id) }
      )
    )

    ;; Update company technicians
    (match (map-get? company-technicians { company: company })
      existing-techs
      (if (is-none (index-of (get technician-list existing-techs) technician))
        (map-set company-technicians
          { company: company }
          { technician-list: (unwrap! (as-max-len? (append (get technician-list existing-techs) technician) u50) ERR-INVALID-INPUT) }
        )
        true
      )
      (map-set company-technicians
        { company: company }
        { technician-list: (list technician) }
      )
    )

    ;; Increment certification ID counter
    (var-set next-cert-id (+ cert-id u1))

    (ok cert-id)
  )
)

(define-public (renew-certification (cert-id uint) (additional-training-hours uint))
  (let
    (
      (cert-data (unwrap! (map-get? certifications { cert-id: cert-id }) ERR-NOT-FOUND))
      (requirements (unwrap! (get-specialization-requirements (get specialization cert-data)) ERR-NOT-FOUND))
      (new-expiry (+ block-height (get renewal-period-blocks requirements)))
      (updated-training (+ (get training-hours cert-data) additional-training-hours))
    )
    (asserts! (is-eq tx-sender (get technician cert-data)) ERR-NOT-AUTHORIZED)
    (asserts! (>= additional-training-hours u8) ERR-INVALID-INPUT) ;; Minimum continuing education

    (map-set certifications
      { cert-id: cert-id }
      (merge cert-data {
        expiry-date: new-expiry,
        training-hours: updated-training,
        is-active: true
      })
    )

    (ok new-expiry)
  )
)

(define-public (suspend-certification (cert-id uint))
  (let
    (
      (cert-data (unwrap! (map-get? certifications { cert-id: cert-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)

    (map-set certifications
      { cert-id: cert-id }
      (merge cert-data { is-active: false })
    )

    (ok true)
  )
)

(define-public (add-specialization-requirement
  (specialization (string-ascii 100))
  (min-experience uint)
  (min-training-hours uint)
  (requires-equipment-cert bool)
  (renewal-period-blocks uint)
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> (len specialization) u0) ERR-INVALID-INPUT)
    (asserts! (> renewal-period-blocks u0) ERR-INVALID-INPUT)

    (map-set specialization-requirements
      { specialization: specialization }
      {
        min-experience: min-experience,
        min-training-hours: min-training-hours,
        requires-equipment-cert: requires-equipment-cert,
        renewal-period-blocks: renewal-period-blocks
      }
    )

    (ok true)
  )
)

(define-public (update-certification-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> new-fee u0) ERR-INVALID-INPUT)
    (var-set certification-fee new-fee)
    (ok new-fee)
  )
)
