;; title: effluent-monitor
;; version: 1.0.0
;; summary: Monitors industrial effluent discharge, tests contaminant concentrations, tracks permit limits, reports violations, and ensures environmental compliance
;; description: A comprehensive smart contract for tracking factory wastewater discharges, monitoring contaminant levels,
;;              enforcing permit compliance, and reporting environmental violations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-permit-expired (err u105))
(define-constant err-limit-exceeded (err u106))
(define-constant err-not-active (err u107))

;; Violation severity levels
(define-constant severity-minor u1)
(define-constant severity-moderate u2)
(define-constant severity-major u3)
(define-constant severity-critical u4)

;; Facility status
(define-constant status-active u1)
(define-constant status-suspended u2)
(define-constant status-inactive u3)

;; Data Variables
(define-data-var facility-id-nonce uint u0)
(define-data-var discharge-id-nonce uint u0)
(define-data-var test-id-nonce uint u0)
(define-data-var permit-id-nonce uint u0)
(define-data-var violation-id-nonce uint u0)

;; Data Maps

;; Facilities
(define-map facilities
  uint
  {
    operator: principal,
    facility-name: (string-ascii 128),
    location: (string-ascii 256),
    industry-type: (string-ascii 64),
    registration-date: uint,
    status: uint,
    current-permit-id: (optional uint)
  }
)

;; Discharge Records
(define-map discharge-records
  uint
  {
    facility-id: uint,
    volume-liters: uint,
    discharge-point: (string-ascii 128),
    discharge-timestamp: uint,
    operator: principal,
    has-violations: bool
  }
)

;; Contaminant Tests
(define-map contaminant-tests
  uint
  {
    discharge-id: uint,
    contaminant-type: (string-ascii 64),
    concentration: uint,
    permit-limit: uint,
    laboratory: principal,
    test-timestamp: uint,
    passed: bool,
    unit: (string-ascii 32)
  }
)

;; Permits
(define-map permits
  uint
  {
    facility-id: uint,
    issue-date: uint,
    expiration-date: uint,
    max-daily-volume: uint,
    max-monthly-volume: uint,
    special-conditions: (string-ascii 512),
    is-active: bool,
    issued-by: principal
  }
)

;; Violations
(define-map violations
  uint
  {
    facility-id: uint,
    discharge-id: (optional uint),
    violation-type: (string-ascii 128),
    severity: uint,
    detection-timestamp: uint,
    reported-by: principal,
    corrective-action: (string-ascii 512),
    is-resolved: bool,
    resolution-date: (optional uint)
  }
)

;; Facility operator mapping
(define-map operator-facilities principal (list 50 uint))

;; Authorized laboratories
(define-map authorized-labs principal bool)

;; Authorized regulators
(define-map authorized-regulators principal bool)

;; Discharge to tests mapping
(define-map discharge-tests uint (list 20 uint))

;; Facility violations mapping
(define-map facility-violations uint (list 100 uint))

;; Public Functions

;; Register a new facility
(define-public (register-facility (facility-name (string-ascii 128)) (location (string-ascii 256)) (industry-type (string-ascii 64)))
  (let
    (
      (new-id (+ (var-get facility-id-nonce) u1))
      (operator-facilities-list (default-to (list) (map-get? operator-facilities tx-sender)))
    )
    (asserts! (> (len facility-name) u0) err-invalid-input)
    (asserts! (> (len location) u0) err-invalid-input)
    
    (map-set facilities new-id
      {
        operator: tx-sender,
        facility-name: facility-name,
        location: location,
        industry-type: industry-type,
        registration-date: block-height,
        status: status-active,
        current-permit-id: none
      }
    )
    
    (map-set operator-facilities tx-sender
      (unwrap! (as-max-len? (append operator-facilities-list new-id) u50) err-invalid-input)
    )
    
    (var-set facility-id-nonce new-id)
    (ok new-id)
  )
)

;; Issue a permit
(define-public (issue-permit (facility-id uint) (expiration-date uint) (max-daily-volume uint) (max-monthly-volume uint) (special-conditions (string-ascii 512)))
  (let
    (
      (facility (unwrap! (map-get? facilities facility-id) err-not-found))
      (new-permit-id (+ (var-get permit-id-nonce) u1))
    )
    (asserts! (is-regulator tx-sender) err-unauthorized)
    (asserts! (> expiration-date block-height) err-invalid-input)
    (asserts! (> max-daily-volume u0) err-invalid-input)
    
    (map-set permits new-permit-id
      {
        facility-id: facility-id,
        issue-date: block-height,
        expiration-date: expiration-date,
        max-daily-volume: max-daily-volume,
        max-monthly-volume: max-monthly-volume,
        special-conditions: special-conditions,
        is-active: true,
        issued-by: tx-sender
      }
    )
    
    (map-set facilities facility-id
      (merge facility { current-permit-id: (some new-permit-id) })
    )
    
    (var-set permit-id-nonce new-permit-id)
    (ok new-permit-id)
  )
)

;; Record a discharge
(define-public (record-discharge (facility-id uint) (volume-liters uint) (discharge-point (string-ascii 128)))
  (let
    (
      (facility (unwrap! (map-get? facilities facility-id) err-not-found))
      (new-discharge-id (+ (var-get discharge-id-nonce) u1))
    )
    (asserts! (is-eq (get operator facility) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status facility) status-active) err-not-active)
    (asserts! (> volume-liters u0) err-invalid-input)
    (asserts! (> (len discharge-point) u0) err-invalid-input)
    
    ;; Check if facility has valid permit
    (unwrap!
      (match (get current-permit-id facility)
        permit-id
          (let ((permit (unwrap! (map-get? permits permit-id) err-not-found)))
            (asserts! (< block-height (get expiration-date permit)) err-permit-expired)
            (asserts! (get is-active permit) err-not-active)
            (ok true)
          )
        (err err-not-found)
      )
      err-not-found
    )
    
    (map-set discharge-records new-discharge-id
      {
        facility-id: facility-id,
        volume-liters: volume-liters,
        discharge-point: discharge-point,
        discharge-timestamp: block-height,
        operator: tx-sender,
        has-violations: false
      }
    )
    
    (var-set discharge-id-nonce new-discharge-id)
    (ok new-discharge-id)
  )
)

;; Submit contaminant test results
(define-public (submit-test-results (discharge-id uint) (contaminant-type (string-ascii 64)) (concentration uint) (permit-limit uint) (unit (string-ascii 32)))
  (let
    (
      (discharge (unwrap! (map-get? discharge-records discharge-id) err-not-found))
      (facility-id (get facility-id discharge))
      (new-test-id (+ (var-get test-id-nonce) u1))
      (test-passed (<= concentration permit-limit))
      (current-tests (default-to (list) (map-get? discharge-tests discharge-id)))
    )
    (asserts! (is-lab-authorized tx-sender) err-unauthorized)
    (asserts! (> (len contaminant-type) u0) err-invalid-input)
    (asserts! (> permit-limit u0) err-invalid-input)
    
    (map-set contaminant-tests new-test-id
      {
        discharge-id: discharge-id,
        contaminant-type: contaminant-type,
        concentration: concentration,
        permit-limit: permit-limit,
        laboratory: tx-sender,
        test-timestamp: block-height,
        passed: test-passed,
        unit: unit
      }
    )
    
    (map-set discharge-tests discharge-id
      (unwrap! (as-max-len? (append current-tests new-test-id) u20) err-invalid-input)
    )
    
    (var-set test-id-nonce new-test-id)
    
    ;; Auto-report violation if test failed
    (if (not test-passed)
      (begin
        (try! (report-violation-internal facility-id (some discharge-id) contaminant-type severity-major))
        (map-set discharge-records discharge-id
          (merge discharge { has-violations: true })
        )
        (ok new-test-id)
      )
      (ok new-test-id)
    )
  )
)

;; Report a violation
(define-public (report-violation (facility-id uint) (discharge-id (optional uint)) (violation-type (string-ascii 128)) (severity uint) (corrective-action (string-ascii 512)))
  (let
    (
      (facility (unwrap! (map-get? facilities facility-id) err-not-found))
      (new-violation-id (+ (var-get violation-id-nonce) u1))
      (current-violations (default-to (list) (map-get? facility-violations facility-id)))
    )
    (asserts! (is-regulator tx-sender) err-unauthorized)
    (asserts! (> (len violation-type) u0) err-invalid-input)
    (asserts! (and (>= severity severity-minor) (<= severity severity-critical)) err-invalid-input)
    
    (map-set violations new-violation-id
      {
        facility-id: facility-id,
        discharge-id: discharge-id,
        violation-type: violation-type,
        severity: severity,
        detection-timestamp: block-height,
        reported-by: tx-sender,
        corrective-action: corrective-action,
        is-resolved: false,
        resolution-date: none
      }
    )
    
    (map-set facility-violations facility-id
      (unwrap! (as-max-len? (append current-violations new-violation-id) u100) err-invalid-input)
    )
    
    (var-set violation-id-nonce new-violation-id)
    
    ;; Suspend facility if critical violation
    (if (is-eq severity severity-critical)
      (map-set facilities facility-id
        (merge facility { status: status-suspended })
      )
      true
    )
    
    (ok new-violation-id)
  )
)

;; Resolve a violation
(define-public (resolve-violation (violation-id uint))
  (let
    (
      (violation (unwrap! (map-get? violations violation-id) err-not-found))
    )
    (asserts! (is-regulator tx-sender) err-unauthorized)
    (asserts! (not (get is-resolved violation)) err-invalid-input)
    
    (map-set violations violation-id
      (merge violation {
        is-resolved: true,
        resolution-date: (some block-height)
      })
    )
    
    (ok true)
  )
)

;; Update facility status
(define-public (update-facility-status (facility-id uint) (new-status uint))
  (let
    (
      (facility (unwrap! (map-get? facilities facility-id) err-not-found))
    )
    (asserts! (is-regulator tx-sender) err-unauthorized)
    (asserts! (and (>= new-status status-active) (<= new-status status-inactive)) err-invalid-input)
    
    (map-set facilities facility-id
      (merge facility { status: new-status })
    )
    
    (ok true)
  )
)

;; Authorize a laboratory
(define-public (authorize-laboratory (lab principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-labs lab true)
    (ok true)
  )
)

;; Authorize a regulator
(define-public (authorize-regulator (regulator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-regulators regulator true)
    (ok true)
  )
)

;; Deactivate a permit
(define-public (deactivate-permit (permit-id uint))
  (let
    (
      (permit (unwrap! (map-get? permits permit-id) err-not-found))
    )
    (asserts! (is-regulator tx-sender) err-unauthorized)
    
    (map-set permits permit-id
      (merge permit { is-active: false })
    )
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get facility information
(define-read-only (get-facility (facility-id uint))
  (ok (map-get? facilities facility-id))
)

;; Get discharge record
(define-read-only (get-discharge (discharge-id uint))
  (ok (map-get? discharge-records discharge-id))
)

;; Get contaminant test
(define-read-only (get-test (test-id uint))
  (ok (map-get? contaminant-tests test-id))
)

;; Get permit
(define-read-only (get-permit (permit-id uint))
  (ok (map-get? permits permit-id))
)

;; Get violation
(define-read-only (get-violation (violation-id uint))
  (ok (map-get? violations violation-id))
)

;; Get facilities by operator
(define-read-only (get-operator-facilities (operator principal))
  (ok (map-get? operator-facilities operator))
)

;; Get tests for discharge
(define-read-only (get-discharge-tests (discharge-id uint))
  (ok (map-get? discharge-tests discharge-id))
)

;; Get violations for facility
(define-read-only (get-facility-violations (facility-id uint))
  (ok (map-get? facility-violations facility-id))
)

;; Check if laboratory is authorized
(define-read-only (is-lab-authorized (lab principal))
  (default-to false (map-get? authorized-labs lab))
)

;; Check if regulator is authorized
(define-read-only (is-regulator (regulator principal))
  (or
    (is-eq regulator contract-owner)
    (default-to false (map-get? authorized-regulators regulator))
  )
)

;; Get facility count
(define-read-only (get-facility-count)
  (ok (var-get facility-id-nonce))
)

;; Get discharge count
(define-read-only (get-discharge-count)
  (ok (var-get discharge-id-nonce))
)

;; Get test count
(define-read-only (get-test-count)
  (ok (var-get test-id-nonce))
)

;; Get violation count
(define-read-only (get-violation-count)
  (ok (var-get violation-id-nonce))
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; Check if permit is valid
(define-read-only (is-permit-valid (permit-id uint))
  (match (map-get? permits permit-id)
    permit
      (ok (and
        (get is-active permit)
        (< block-height (get expiration-date permit))
      ))
    (ok false)
  )
)

;; Private Functions

;; Internal function to report violation (used by automated checks)
(define-private (report-violation-internal (facility-id uint) (discharge-id (optional uint)) (violation-type (string-ascii 128)) (severity uint))
  (let
    (
      (new-violation-id (+ (var-get violation-id-nonce) u1))
      (current-violations (default-to (list) (map-get? facility-violations facility-id)))
    )
    (map-set violations new-violation-id
      {
        facility-id: facility-id,
        discharge-id: discharge-id,
        violation-type: violation-type,
        severity: severity,
        detection-timestamp: block-height,
        reported-by: contract-owner,
        corrective-action: "Automated violation detection - awaiting corrective action plan",
        is-resolved: false,
        resolution-date: none
      }
    )
    
    (map-set facility-violations facility-id
      (unwrap! (as-max-len? (append current-violations new-violation-id) u100) err-invalid-input)
    )
    
    (var-set violation-id-nonce new-violation-id)
    (ok new-violation-id)
  )
)

