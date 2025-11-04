;; Medical Equipment Sharing - Equipment Coordinator
;; Track equipment availability, coordinate transfers between facilities, schedule maintenance, optimize utilization, and manage reservations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-conflict (err u105))
(define-constant err-unavailable (err u106))
(define-constant err-invalid-status (err u107))

;; Equipment Status Constants
(define-constant status-available "available")
(define-constant status-reserved "reserved")
(define-constant status-in-transit "in-transit")
(define-constant status-maintenance "maintenance")
(define-constant status-offline "offline")

;; Transfer Status Constants
(define-constant transfer-requested "requested")
(define-constant transfer-approved "approved")
(define-constant transfer-in-transit "in-transit")
(define-constant transfer-completed "completed")
(define-constant transfer-cancelled "cancelled")

;; Data Variables
(define-data-var equipment-nonce uint u0)
(define-data-var reservation-nonce uint u0)
(define-data-var transfer-nonce uint u0)
(define-data-var maintenance-nonce uint u0)
(define-data-var facility-nonce uint u0)

;; Data Maps
(define-map equipment-registry
  { equipment-id: uint }
  {
    equipment-name: (string-utf8 100),
    equipment-type: (string-ascii 50),
    model: (string-utf8 100),
    serial-number: (string-ascii 50),
    current-facility: (string-utf8 100),
    owner-facility: (string-utf8 100),
    status: (string-ascii 20),
    acquisition-cost: uint,
    registered-at: uint,
    registered-by: principal,
    total-usage-hours: uint,
    total-transfers: uint,
    last-maintenance: uint,
    certification-valid-until: uint
  }
)

(define-map reservations
  { reservation-id: uint }
  {
    equipment-id: uint,
    requesting-facility: (string-utf8 100),
    start-date: uint,
    end-date: uint,
    purpose: (string-utf8 300),
    status: (string-ascii 20),
    created-at: uint,
    created-by: principal,
    approved-by: (optional principal),
    approved-at: (optional uint)
  }
)

(define-map equipment-transfers
  { transfer-id: uint }
  {
    equipment-id: uint,
    from-facility: (string-utf8 100),
    to-facility: (string-utf8 100),
    requested-by: principal,
    requested-at: uint,
    approved-by: (optional principal),
    approved-at: (optional uint),
    transfer-date: uint,
    expected-return: (optional uint),
    status: (string-ascii 20),
    reason: (string-utf8 300),
    transport-details: (optional (string-utf8 500)),
    completed-at: (optional uint),
    received-by: (optional principal)
  }
)

(define-map maintenance-records
  { maintenance-id: uint }
  {
    equipment-id: uint,
    maintenance-type: (string-ascii 50),
    scheduled-date: uint,
    completed-date: (optional uint),
    service-provider: (string-utf8 100),
    cost: uint,
    description: (string-utf8 500),
    performed-by: (optional principal),
    status: (string-ascii 20),
    next-service-due: (optional uint)
  }
)

(define-map authorized-facilities
  { facility-id: (string-utf8 100) }
  {
    facility-name: (string-utf8 100),
    facility-type: (string-ascii 50),
    administrator: principal,
    authorized: bool,
    joined-at: uint,
    equipment-owned: uint,
    total-reservations: uint
  }
)

(define-map facility-managers
  { manager: principal }
  { 
    facility-id: (string-utf8 100),
    authorized: bool,
    role: (string-ascii 30)
  }
)

(define-map utilization-metrics
  { equipment-id: uint, period: uint }
  {
    usage-hours: uint,
    reservations-count: uint,
    transfer-count: uint,
    utilization-rate: uint,
    revenue-generated: uint
  }
)

;; Read-only functions
(define-read-only (get-equipment (equipment-id uint))
  (map-get? equipment-registry { equipment-id: equipment-id })
)

(define-read-only (get-reservation (reservation-id uint))
  (map-get? reservations { reservation-id: reservation-id })
)

(define-read-only (get-transfer (transfer-id uint))
  (map-get? equipment-transfers { transfer-id: transfer-id })
)

(define-read-only (get-maintenance-record (maintenance-id uint))
  (map-get? maintenance-records { maintenance-id: maintenance-id })
)

(define-read-only (get-facility (facility-id (string-utf8 100)))
  (map-get? authorized-facilities { facility-id: facility-id })
)

(define-read-only (is-facility-manager (manager principal))
  (default-to false (get authorized (map-get? facility-managers { manager: manager })))
)

(define-read-only (get-equipment-count)
  (var-get equipment-nonce)
)

(define-read-only (get-total-reservations)
  (var-get reservation-nonce)
)

(define-read-only (get-total-transfers)
  (var-get transfer-nonce)
)

;; Administrative functions
(define-public (authorize-facility 
  (facility-id (string-utf8 100))
  (facility-name (string-utf8 100))
  (facility-type (string-ascii 50))
  (admin principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    (ok (map-set authorized-facilities { facility-id: facility-id }
      { facility-name: facility-name, facility-type: facility-type, administrator: admin,
        authorized: true, joined-at: block-height, equipment-owned: u0, total-reservations: u0 }))
  )
)

(define-public (authorize-manager (manager principal) (facility-id (string-utf8 100)) (role (string-ascii 30)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    (ok (map-set facility-managers { manager: manager }
      { facility-id: facility-id, authorized: true, role: role }))
  )
)

(define-public (revoke-manager (manager principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    (ok (map-set facility-managers { manager: manager }
      { facility-id: u"", authorized: false, role: "" }))
  )
)

;; Equipment Management
(define-public (register-equipment
  (name (string-utf8 100))
  (equip-type (string-ascii 50))
  (model (string-utf8 100))
  (serial (string-ascii 50))
  (facility (string-utf8 100))
  (cost uint)
  (cert-valid-until uint))
  (let
    ((equipment-id (var-get equipment-nonce))
     (facility-data (unwrap! (map-get? authorized-facilities { facility-id: facility }) err-not-found)))
    (asserts! (or (is-eq tx-sender contract-owner) (is-facility-manager tx-sender)) err-unauthorized)
    (map-set equipment-registry { equipment-id: equipment-id }
      { equipment-name: name, equipment-type: equip-type, model: model, serial-number: serial,
        current-facility: facility, owner-facility: facility, status: status-available,
        acquisition-cost: cost, registered-at: block-height, registered-by: tx-sender,
        total-usage-hours: u0, total-transfers: u0, last-maintenance: block-height,
        certification-valid-until: cert-valid-until })
    (map-set authorized-facilities { facility-id: facility }
      (merge facility-data { equipment-owned: (+ (get equipment-owned facility-data) u1) }))
    (var-set equipment-nonce (+ equipment-id u1))
    (ok equipment-id)
  )
)

(define-public (update-equipment-status (equipment-id uint) (new-status (string-ascii 20)))
  (let ((equipment-data (unwrap! (map-get? equipment-registry { equipment-id: equipment-id }) err-not-found)))
    (asserts! (or (is-eq tx-sender contract-owner) (is-facility-manager tx-sender)) err-unauthorized)
    (ok (map-set equipment-registry { equipment-id: equipment-id }
      (merge equipment-data { status: new-status })))
  )
)

(define-public (update-equipment-location (equipment-id uint) (new-facility (string-utf8 100)))
  (let ((equipment-data (unwrap! (map-get? equipment-registry { equipment-id: equipment-id }) err-not-found)))
    (asserts! (or (is-eq tx-sender contract-owner) (is-facility-manager tx-sender)) err-unauthorized)
    (ok (map-set equipment-registry { equipment-id: equipment-id }
      (merge equipment-data { current-facility: new-facility })))
  )
)

;; Reservation Management
(define-public (create-reservation
  (equipment-id uint)
  (start-date uint)
  (end-date uint)
  (facility (string-utf8 100))
  (purpose (string-utf8 300)))
  (let
    ((reservation-id (var-get reservation-nonce))
     (equipment-data (unwrap! (map-get? equipment-registry { equipment-id: equipment-id }) err-not-found))
     (facility-data (unwrap! (map-get? authorized-facilities { facility-id: facility }) err-not-found)))
    (asserts! (is-facility-manager tx-sender) err-unauthorized)
    (asserts! (is-eq (get status equipment-data) status-available) err-unavailable)
    (asserts! (< start-date end-date) err-invalid-input)
    (map-set reservations { reservation-id: reservation-id }
      { equipment-id: equipment-id, requesting-facility: facility, start-date: start-date,
        end-date: end-date, purpose: purpose, status: "pending", created-at: block-height,
        created-by: tx-sender, approved-by: none, approved-at: none })
    (map-set authorized-facilities { facility-id: facility }
      (merge facility-data { total-reservations: (+ (get total-reservations facility-data) u1) }))
    (var-set reservation-nonce (+ reservation-id u1))
    (ok reservation-id)
  )
)

(define-public (approve-reservation (reservation-id uint))
  (let
    ((reservation-data (unwrap! (map-get? reservations { reservation-id: reservation-id }) err-not-found))
     (equipment-data (unwrap! (map-get? equipment-registry { equipment-id: (get equipment-id reservation-data) }) err-not-found)))
    (asserts! (or (is-eq tx-sender contract-owner) (is-facility-manager tx-sender)) err-unauthorized)
    (asserts! (is-eq (get status reservation-data) "pending") err-invalid-status)
    (map-set reservations { reservation-id: reservation-id }
      (merge reservation-data { status: "approved", approved-by: (some tx-sender), approved-at: (some block-height) }))
    (ok (map-set equipment-registry { equipment-id: (get equipment-id reservation-data) }
      (merge equipment-data { status: status-reserved })))
  )
)

(define-public (cancel-reservation (reservation-id uint))
  (let ((reservation-data (unwrap! (map-get? reservations { reservation-id: reservation-id }) err-not-found)))
    (asserts! (or (is-eq tx-sender (get created-by reservation-data)) (is-eq tx-sender contract-owner)) err-unauthorized)
    (ok (map-set reservations { reservation-id: reservation-id }
      (merge reservation-data { status: "cancelled" })))
  )
)

;; Transfer Coordination
(define-public (request-transfer
  (equipment-id uint)
  (to-facility (string-utf8 100))
  (transfer-date uint)
  (reason (string-utf8 300))
  (expected-return (optional uint)))
  (let
    ((transfer-id (var-get transfer-nonce))
     (equipment-data (unwrap! (map-get? equipment-registry { equipment-id: equipment-id }) err-not-found)))
    (asserts! (is-facility-manager tx-sender) err-unauthorized)
    (unwrap! (map-get? authorized-facilities { facility-id: to-facility }) err-not-found)
    (map-set equipment-transfers { transfer-id: transfer-id }
      { equipment-id: equipment-id, from-facility: (get current-facility equipment-data),
        to-facility: to-facility, requested-by: tx-sender, requested-at: block-height,
        approved-by: none, approved-at: none, transfer-date: transfer-date,
        expected-return: expected-return, status: transfer-requested, reason: reason,
        transport-details: none, completed-at: none, received-by: none })
    (var-set transfer-nonce (+ transfer-id u1))
    (ok transfer-id)
  )
)

(define-public (approve-transfer (transfer-id uint))
  (let ((transfer-data (unwrap! (map-get? equipment-transfers { transfer-id: transfer-id }) err-not-found)))
    (asserts! (or (is-eq tx-sender contract-owner) (is-facility-manager tx-sender)) err-unauthorized)
    (asserts! (is-eq (get status transfer-data) transfer-requested) err-invalid-status)
    (ok (map-set equipment-transfers { transfer-id: transfer-id }
      (merge transfer-data { status: transfer-approved, approved-by: (some tx-sender), approved-at: (some block-height) })))
  )
)

(define-public (complete-transfer (transfer-id uint) (transport-info (string-utf8 500)))
  (let
    ((transfer-data (unwrap! (map-get? equipment-transfers { transfer-id: transfer-id }) err-not-found))
     (equipment-data (unwrap! (map-get? equipment-registry { equipment-id: (get equipment-id transfer-data) }) err-not-found)))
    (asserts! (is-facility-manager tx-sender) err-unauthorized)
    (asserts! (is-eq (get status transfer-data) transfer-approved) err-invalid-status)
    (map-set equipment-transfers { transfer-id: transfer-id }
      (merge transfer-data { status: transfer-completed, transport-details: (some transport-info),
        completed-at: (some block-height), received-by: (some tx-sender) }))
    (map-set equipment-registry { equipment-id: (get equipment-id transfer-data) }
      (merge equipment-data { current-facility: (get to-facility transfer-data), status: status-available,
        total-transfers: (+ (get total-transfers equipment-data) u1) }))
    (ok true)
  )
)

;; Maintenance Scheduling
(define-public (schedule-maintenance
  (equipment-id uint)
  (maint-type (string-ascii 50))
  (scheduled-date uint)
  (service-provider (string-utf8 100))
  (estimated-cost uint)
  (description (string-utf8 500)))
  (let
    ((maintenance-id (var-get maintenance-nonce))
     (equipment-data (unwrap! (map-get? equipment-registry { equipment-id: equipment-id }) err-not-found)))
    (asserts! (or (is-eq tx-sender contract-owner) (is-facility-manager tx-sender)) err-unauthorized)
    (map-set maintenance-records { maintenance-id: maintenance-id }
      { equipment-id: equipment-id, maintenance-type: maint-type, scheduled-date: scheduled-date,
        completed-date: none, service-provider: service-provider, cost: estimated-cost,
        description: description, performed-by: none, status: "scheduled", next-service-due: none })
    (map-set equipment-registry { equipment-id: equipment-id }
      (merge equipment-data { status: status-maintenance }))
    (var-set maintenance-nonce (+ maintenance-id u1))
    (ok maintenance-id)
  )
)

(define-public (complete-maintenance (maintenance-id uint) (actual-cost uint) (next-service uint))
  (let
    ((maintenance-data (unwrap! (map-get? maintenance-records { maintenance-id: maintenance-id }) err-not-found))
     (equipment-data (unwrap! (map-get? equipment-registry { equipment-id: (get equipment-id maintenance-data) }) err-not-found)))
    (asserts! (or (is-eq tx-sender contract-owner) (is-facility-manager tx-sender)) err-unauthorized)
    (map-set maintenance-records { maintenance-id: maintenance-id }
      (merge maintenance-data { completed-date: (some block-height), cost: actual-cost,
        performed-by: (some tx-sender), status: "completed", next-service-due: (some next-service) }))
    (ok (map-set equipment-registry { equipment-id: (get equipment-id maintenance-data) }
      (merge equipment-data { status: status-available, last-maintenance: block-height })))
  )
)

;; Utilization Tracking
(define-public (record-utilization
  (equipment-id uint)
  (period uint)
  (usage-hours uint)
  (reservations-count uint)
  (revenue uint))
  (let
    ((equipment-data (unwrap! (map-get? equipment-registry { equipment-id: equipment-id }) err-not-found))
     (utilization-rate (if (> usage-hours u0) (/ (* usage-hours u100) (* u24 u30)) u0)))
    (asserts! (or (is-eq tx-sender contract-owner) (is-facility-manager tx-sender)) err-unauthorized)
    (map-set utilization-metrics { equipment-id: equipment-id, period: period }
      { usage-hours: usage-hours, reservations-count: reservations-count,
        transfer-count: (get total-transfers equipment-data), utilization-rate: utilization-rate,
        revenue-generated: revenue })
    (ok (map-set equipment-registry { equipment-id: equipment-id }
      (merge equipment-data { total-usage-hours: (+ (get total-usage-hours equipment-data) usage-hours) })))
  )
)

