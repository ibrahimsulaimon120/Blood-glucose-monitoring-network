;; Blood Glucose Monitoring Network - Coordinator Contract
;; Aggregates CGM data, triggers alerts, coordinates provider notifications,
;; optimizes insulin dosing, and tracks patient outcomes

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-value (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-status (err u105))

;; Glucose thresholds (mg/dL)
(define-constant hypoglycemia-threshold u70)
(define-constant hyperglycemia-threshold u250)
(define-constant critical-low u54)
(define-constant critical-high u400)

;; Data Variables
(define-data-var patient-count uint u0)
(define-data-var reading-count uint u0)
(define-data-var alert-count uint u0)
(define-data-var provider-count uint u0)

;; Data Maps

;; Patient profiles
(define-map patients
  { patient-id: uint }
  {
    registered-at: uint,
    age: uint,
    diabetes-type: uint,
    target-max: uint,
    target-min: uint,
    active: bool,
    last-reading-time: uint,
    total-readings: uint,
    alert-count: uint
  }
)

;; Glucose readings
(define-map glucose-readings
  { reading-id: uint }
  {
    patient-id: uint,
    glucose-value: uint,
    timestamp: uint,
    below-target: bool,
    above-target: bool,
    critical: bool
  }
)

;; Patient reading index (maps patient to their readings)
(define-map patient-readings
  { patient-id: uint, reading-index: uint }
  { reading-id: uint }
)

;; Alerts
(define-map alerts
  { alert-id: uint }
  {
    patient-id: uint,
    alert-type: (string-ascii 20),
    severity: uint,
    glucose-value: uint,
    triggered-at: uint,
    acknowledged: bool,
    acknowledged-by: (optional principal),
    acknowledged-at: (optional uint)
  }
)

;; Healthcare providers
(define-map providers
  { provider-id: principal }
  {
    registered-at: uint,
    specialization: (string-ascii 50),
    active: bool,
    patients-assigned: uint,
    alerts-handled: uint
  }
)

;; Provider-patient assignments
(define-map provider-assignments
  { patient-id: uint, provider-id: principal }
  { assigned-at: uint, active: bool }
)

;; Insulin dosing plans
(define-map dosing-plans
  { patient-id: uint }
  {
    basal-rate: uint,
    carb-ratio: uint,
    correction-factor: uint,
    target-glucose: uint,
    last-updated: uint,
    updated-by: principal
  }
)

;; Patient outcomes tracking
(define-map patient-outcomes
  { patient-id: uint, period: uint }
  {
    average-glucose: uint,
    time-in-range: uint,
    time-below-range: uint,
    time-above-range: uint,
    hypoglycemic-events: uint,
    hba1c-estimate: uint
  }
)

;; Read-only functions

(define-read-only (get-patient (patient-id uint))
  (map-get? patients { patient-id: patient-id })
)

(define-read-only (get-reading (reading-id uint))
  (map-get? glucose-readings { reading-id: reading-id })
)

(define-read-only (get-patient-reading (patient-id uint) (reading-index uint))
  (match (map-get? patient-readings { patient-id: patient-id, reading-index: reading-index })
    entry (map-get? glucose-readings { reading-id: (get reading-id entry) })
    none
  )
)

(define-read-only (get-alert (alert-id uint))
  (map-get? alerts { alert-id: alert-id })
)

(define-read-only (get-provider (provider-id principal))
  (map-get? providers { provider-id: provider-id })
)

(define-read-only (get-dosing-plan (patient-id uint))
  (map-get? dosing-plans { patient-id: patient-id })
)

(define-read-only (get-patient-outcomes (patient-id uint) (period uint))
  (map-get? patient-outcomes { patient-id: patient-id, period: period })
)

(define-read-only (is-provider-assigned (patient-id uint) (provider-id principal))
  (match (map-get? provider-assignments { patient-id: patient-id, provider-id: provider-id })
    assignment (get active assignment)
    false
  )
)

(define-read-only (get-patient-count)
  (var-get patient-count)
)

(define-read-only (get-reading-count)
  (var-get reading-count)
)

(define-read-only (get-alert-count)
  (var-get alert-count)
)

;; Public functions

;; Register a new patient
(define-public (register-patient (patient-id uint) (age uint) (diabetes-type uint) (target-max uint) (target-min uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? patients { patient-id: patient-id })) err-already-exists)
    (asserts! (and (>= age u1) (<= age u120)) err-invalid-value)
    (asserts! (or (is-eq diabetes-type u1) (is-eq diabetes-type u2)) err-invalid-value)
    (asserts! (and (> target-max target-min) (>= target-min u70) (<= target-max u180)) err-invalid-value)
    
    (map-set patients
      { patient-id: patient-id }
      {
        registered-at: block-height,
        age: age,
        diabetes-type: diabetes-type,
        target-max: target-max,
        target-min: target-min,
        active: true,
        last-reading-time: u0,
        total-readings: u0,
        alert-count: u0
      }
    )
    (var-set patient-count (+ (var-get patient-count) u1))
    (ok true)
  )
)

;; Record a glucose reading
(define-public (record-glucose-reading (patient-id uint) (glucose-value uint))
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
      (reading-id (var-get reading-count))
      (patient-reading-index (get total-readings patient))
      (below-target (< glucose-value (get target-min patient)))
      (above-target (> glucose-value (get target-max patient)))
      (is-critical (or (<= glucose-value critical-low) (>= glucose-value critical-high)))
    )
    (asserts! (get active patient) err-invalid-status)
    (asserts! (and (>= glucose-value u20) (<= glucose-value u600)) err-invalid-value)
    
    ;; Store the reading
    (map-set glucose-readings
      { reading-id: reading-id }
      {
        patient-id: patient-id,
        glucose-value: glucose-value,
        timestamp: block-height,
        below-target: below-target,
        above-target: above-target,
        critical: is-critical
      }
    )
    
    ;; Index reading for patient
    (map-set patient-readings
      { patient-id: patient-id, reading-index: patient-reading-index }
      { reading-id: reading-id }
    )
    
    ;; Update patient record
    (map-set patients
      { patient-id: patient-id }
      (merge patient {
        last-reading-time: block-height,
        total-readings: (+ (get total-readings patient) u1)
      })
    )
    
    (var-set reading-count (+ reading-id u1))
    
    ;; Trigger alert if needed
    (if (or below-target above-target)
      (begin 
        (try! (create-alert patient-id glucose-value below-target above-target is-critical))
        (ok reading-id)
      )
      (ok reading-id)
    )
  )
)

;; Create an alert (internal helper)
(define-private (create-alert (patient-id uint) (glucose-value uint) (below bool) (above bool) (is-critical bool))
  (let
    (
      (alert-id (var-get alert-count))
      (alert-type (if below "hypoglycemia" "hyperglycemia"))
      (severity (if is-critical u3 (if (or (<= glucose-value hypoglycemia-threshold) (>= glucose-value hyperglycemia-threshold)) u2 u1)))
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
    )
    
    (map-set alerts
      { alert-id: alert-id }
      {
        patient-id: patient-id,
        alert-type: alert-type,
        severity: severity,
        glucose-value: glucose-value,
        triggered-at: block-height,
        acknowledged: false,
        acknowledged-by: none,
        acknowledged-at: none
      }
    )
    
    ;; Update patient alert count
    (map-set patients
      { patient-id: patient-id }
      (merge patient { alert-count: (+ (get alert-count patient) u1) })
    )
    
    (var-set alert-count (+ alert-id u1))
    (ok alert-id)
  )
)

;; Acknowledge an alert
(define-public (acknowledge-alert (alert-id uint))
  (let
    (
      (alert (unwrap! (map-get? alerts { alert-id: alert-id }) err-not-found))
      (provider (unwrap! (map-get? providers { provider-id: tx-sender }) err-unauthorized))
    )
    (asserts! (not (get acknowledged alert)) err-invalid-status)
    (asserts! (get active provider) err-invalid-status)
    
    (map-set alerts
      { alert-id: alert-id }
      (merge alert {
        acknowledged: true,
        acknowledged-by: (some tx-sender),
        acknowledged-at: (some block-height)
      })
    )
    
    ;; Update provider stats
    (map-set providers
      { provider-id: tx-sender }
      (merge provider { alerts-handled: (+ (get alerts-handled provider) u1) })
    )
    
    (ok true)
  )
)

;; Register a healthcare provider
(define-public (register-provider (provider-id principal) (specialization (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? providers { provider-id: provider-id })) err-already-exists)
    
    (map-set providers
      { provider-id: provider-id }
      {
        registered-at: block-height,
        specialization: specialization,
        active: true,
        patients-assigned: u0,
        alerts-handled: u0
      }
    )
    (var-set provider-count (+ (var-get provider-count) u1))
    (ok true)
  )
)

;; Assign provider to patient
(define-public (assign-provider-to-patient (patient-id uint) (provider-id principal))
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
      (provider (unwrap! (map-get? providers { provider-id: provider-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get active patient) err-invalid-status)
    (asserts! (get active provider) err-invalid-status)
    
    (map-set provider-assignments
      { patient-id: patient-id, provider-id: provider-id }
      { assigned-at: block-height, active: true }
    )
    
    (map-set providers
      { provider-id: provider-id }
      (merge provider { patients-assigned: (+ (get patients-assigned provider) u1) })
    )
    
    (ok true)
  )
)

;; Update dosing plan
(define-public (update-dosing-plan (patient-id uint) (basal-rate uint) (carb-ratio uint) (correction-factor uint) (target-glucose uint))
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
      (provider (unwrap! (map-get? providers { provider-id: tx-sender }) err-unauthorized))
    )
    (asserts! (get active patient) err-invalid-status)
    (asserts! (get active provider) err-invalid-status)
    (asserts! (is-provider-assigned patient-id tx-sender) err-unauthorized)
    (asserts! (and (> basal-rate u0) (> carb-ratio u0) (> correction-factor u0)) err-invalid-value)
    (asserts! (and (>= target-glucose u70) (<= target-glucose u180)) err-invalid-value)
    
    (map-set dosing-plans
      { patient-id: patient-id }
      {
        basal-rate: basal-rate,
        carb-ratio: carb-ratio,
        correction-factor: correction-factor,
        target-glucose: target-glucose,
        last-updated: block-height,
        updated-by: tx-sender
      }
    )
    (ok true)
  )
)

;; Record patient outcomes for a period
(define-public (record-patient-outcomes 
  (patient-id uint) 
  (period uint) 
  (average-glucose uint) 
  (time-in-range uint) 
  (time-below-range uint) 
  (time-above-range uint)
  (hypoglycemic-events uint)
  (hba1c-estimate uint)
)
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get active patient) err-invalid-status)
    (asserts! (is-eq (+ (+ time-in-range time-below-range) time-above-range) u100) err-invalid-value)
    
    (map-set patient-outcomes
      { patient-id: patient-id, period: period }
      {
        average-glucose: average-glucose,
        time-in-range: time-in-range,
        time-below-range: time-below-range,
        time-above-range: time-above-range,
        hypoglycemic-events: hypoglycemic-events,
        hba1c-estimate: hba1c-estimate
      }
    )
    (ok true)
  )
)

;; Update patient status
(define-public (update-patient-status (patient-id uint) (active bool))
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set patients
      { patient-id: patient-id }
      (merge patient { active: active })
    )
    (ok true)
  )
)

;; Update provider status
(define-public (update-provider-status (provider-id principal) (active bool))
  (let
    (
      (provider (unwrap! (map-get? providers { provider-id: provider-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set providers
      { provider-id: provider-id }
      (merge provider { active: active })
    )
    (ok true)
  )
)


;; title: glucose-monitor-coordinator
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

