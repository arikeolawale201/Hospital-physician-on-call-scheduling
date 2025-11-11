;; Hospital Physician On-Call Scheduling Smart Contract
;; Manages call schedules, coverage requests, backup coordination, and 24/7 specialty availability

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-conflict (err u105))
(define-constant err-not-available (err u106))
(define-constant err-expired (err u107))

;; Data Variables
(define-data-var schedule-counter uint u0)
(define-data-var coverage-request-counter uint u0)
(define-data-var backup-assignment-counter uint u0)

;; Data Maps

;; Physician registry with specialty and status
(define-map physicians
    principal
    {
        name: (string-ascii 100),
        specialty: (string-ascii 50),
        active: bool,
        registered-at: uint
    }
)

;; Administrator roles
(define-map administrators principal bool)

;; On-call schedules
(define-map schedules
    uint
    {
        physician: principal,
        specialty: (string-ascii 50),
        start-time: uint,
        end-time: uint,
        status: (string-ascii 20),
        created-by: principal,
        created-at: uint
    }
)

;; Coverage requests
(define-map coverage-requests
    uint
    {
        requesting-physician: principal,
        schedule-id: uint,
        reason: (string-ascii 200),
        urgency: (string-ascii 20),
        status: (string-ascii 20),
        created-at: uint
    }
)

;; Backup assignments
(define-map backup-assignments
    uint
    {
        request-id: uint,
        backup-physician: principal,
        original-physician: principal,
        schedule-id: uint,
        confirmed: bool,
        assigned-at: uint
    }
)

;; Physician availability tracking
(define-map physician-availability
    {physician: principal, date: uint}
    {
        available: bool,
        notes: (string-ascii 100)
    }
)

;; Specialty coverage tracking
(define-map specialty-coverage
    {specialty: (string-ascii 50), time-block: uint}
    {
        covered: bool,
        physician: (optional principal)
    }
)

;; Read-only functions

(define-read-only (get-physician (physician principal))
    (map-get? physicians physician)
)

(define-read-only (get-schedule (schedule-id uint))
    (map-get? schedules schedule-id)
)

(define-read-only (get-coverage-request (request-id uint))
    (map-get? coverage-requests request-id)
)

(define-read-only (get-backup-assignment (assignment-id uint))
    (map-get? backup-assignments assignment-id)
)

(define-read-only (get-availability (physician principal) (date uint))
    (map-get? physician-availability {physician: physician, date: date})
)

(define-read-only (get-specialty-coverage (specialty (string-ascii 50)) (time-block uint))
    (map-get? specialty-coverage {specialty: specialty, time-block: time-block})
)

(define-read-only (is-administrator (user principal))
    (default-to false (map-get? administrators user))
)

(define-read-only (get-schedule-counter)
    (ok (var-get schedule-counter))
)

(define-read-only (get-coverage-request-counter)
    (ok (var-get coverage-request-counter))
)

;; Administrator management

(define-public (add-administrator (admin principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set administrators admin true))
    )
)

(define-public (remove-administrator (admin principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-delete administrators admin))
    )
)

;; Physician registration

(define-public (register-physician (physician principal) (name (string-ascii 100)) (specialty (string-ascii 50)))
    (begin
        (asserts! (or (is-eq tx-sender contract-owner) (is-administrator tx-sender)) err-unauthorized)
        (asserts! (is-none (map-get? physicians physician)) err-already-exists)
        (ok (map-set physicians physician {
            name: name,
            specialty: specialty,
            active: true,
            registered-at: block-height
        }))
    )
)

(define-public (update-physician-status (physician principal) (active bool))
    (let
        (
            (physician-data (unwrap! (map-get? physicians physician) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-administrator tx-sender)) err-unauthorized)
        (ok (map-set physicians physician
            (merge physician-data {active: active})
        ))
    )
)

;; Schedule management

(define-public (create-schedule 
    (physician principal) 
    (specialty (string-ascii 50))
    (start-time uint)
    (end-time uint))
    (let
        (
            (new-schedule-id (+ (var-get schedule-counter) u1))
            (physician-data (unwrap! (map-get? physicians physician) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-administrator tx-sender)) err-unauthorized)
        (asserts! (get active physician-data) err-not-available)
        (asserts! (< start-time end-time) err-invalid-input)
        
        (map-set schedules new-schedule-id {
            physician: physician,
            specialty: specialty,
            start-time: start-time,
            end-time: end-time,
            status: "scheduled",
            created-by: tx-sender,
            created-at: block-height
        })
        
        (var-set schedule-counter new-schedule-id)
        (ok new-schedule-id)
    )
)

(define-public (update-schedule-status (schedule-id uint) (new-status (string-ascii 20)))
    (let
        (
            (schedule (unwrap! (map-get? schedules schedule-id) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-administrator tx-sender)) err-unauthorized)
        
        (ok (map-set schedules schedule-id
            (merge schedule {status: new-status})
        ))
    )
)

;; Availability management

(define-public (set-availability (date uint) (available bool) (notes (string-ascii 100)))
    (let
        (
            (physician-data (unwrap! (map-get? physicians tx-sender) err-not-found))
        )
        (ok (map-set physician-availability 
            {physician: tx-sender, date: date}
            {available: available, notes: notes}
        ))
    )
)

;; Coverage request system

(define-public (create-coverage-request 
    (schedule-id uint)
    (reason (string-ascii 200))
    (urgency (string-ascii 20)))
    (let
        (
            (new-request-id (+ (var-get coverage-request-counter) u1))
            (schedule (unwrap! (map-get? schedules schedule-id) err-not-found))
        )
        (asserts! (is-eq tx-sender (get physician schedule)) err-unauthorized)
        
        (map-set coverage-requests new-request-id {
            requesting-physician: tx-sender,
            schedule-id: schedule-id,
            reason: reason,
            urgency: urgency,
            status: "pending",
            created-at: block-height
        })
        
        (var-set coverage-request-counter new-request-id)
        (ok new-request-id)
    )
)

(define-public (update-coverage-request-status (request-id uint) (new-status (string-ascii 20)))
    (let
        (
            (request (unwrap! (map-get? coverage-requests request-id) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-administrator tx-sender)) err-unauthorized)
        
        (ok (map-set coverage-requests request-id
            (merge request {status: new-status})
        ))
    )
)

;; Backup assignment system

(define-public (assign-backup-physician 
    (request-id uint)
    (backup-physician principal))
    (let
        (
            (new-assignment-id (+ (var-get backup-assignment-counter) u1))
            (request (unwrap! (map-get? coverage-requests request-id) err-not-found))
            (schedule (unwrap! (map-get? schedules (get schedule-id request)) err-not-found))
            (backup-data (unwrap! (map-get? physicians backup-physician) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-administrator tx-sender)) err-unauthorized)
        (asserts! (get active backup-data) err-not-available)
        (asserts! (is-eq (get status request) "pending") err-invalid-input)
        
        (map-set backup-assignments new-assignment-id {
            request-id: request-id,
            backup-physician: backup-physician,
            original-physician: (get requesting-physician request),
            schedule-id: (get schedule-id request),
            confirmed: false,
            assigned-at: block-height
        })
        
        (map-set coverage-requests request-id
            (merge request {status: "assigned"})
        )
        
        (var-set backup-assignment-counter new-assignment-id)
        (ok new-assignment-id)
    )
)

(define-public (confirm-backup-assignment (assignment-id uint))
    (let
        (
            (assignment (unwrap! (map-get? backup-assignments assignment-id) err-not-found))
        )
        (asserts! (is-eq tx-sender (get backup-physician assignment)) err-unauthorized)
        
        (ok (map-set backup-assignments assignment-id
            (merge assignment {confirmed: true})
        ))
    )
)

;; Specialty coverage tracking

(define-public (update-specialty-coverage 
    (specialty (string-ascii 50))
    (time-block uint)
    (covered bool)
    (physician (optional principal)))
    (begin
        (asserts! (or (is-eq tx-sender contract-owner) (is-administrator tx-sender)) err-unauthorized)
        
        (ok (map-set specialty-coverage 
            {specialty: specialty, time-block: time-block}
            {covered: covered, physician: physician}
        ))
    )
)

;; Emergency coverage coordination

(define-public (request-emergency-coverage 
    (specialty (string-ascii 50))
    (time-block uint))
    (let
        (
            (coverage (default-to 
                {covered: false, physician: none}
                (map-get? specialty-coverage {specialty: specialty, time-block: time-block})
            ))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-administrator tx-sender)) err-unauthorized)
        
        (ok (map-set specialty-coverage
            {specialty: specialty, time-block: time-block}
            {covered: false, physician: none}
        ))
    )
)

