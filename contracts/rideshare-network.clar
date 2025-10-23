;; Decentralized Ridesharing Network Smart Contract
;; Connects drivers and passengers without intermediaries

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-invalid-fare (err u104))
(define-constant err-insufficient-balance (err u105))
(define-constant err-already-exists (err u106))
(define-constant err-invalid-rating (err u107))
(define-constant err-ride-not-active (err u108))
(define-constant err-not-driver (err u109))
(define-constant err-not-passenger (err u110))

;; Ride Status Constants
(define-constant status-requested u1)
(define-constant status-accepted u2)
(define-constant status-in-progress u3)
(define-constant status-completed u4)
(define-constant status-cancelled u5)
(define-constant status-disputed u6)

;; Data Variables
(define-data-var ride-nonce uint u0)
(define-data-var dispute-nonce uint u0)

;; Data Maps

;; Driver Registry
(define-map drivers
  { driver: principal }
  {
    active: bool,
    total-rides: uint,
    rating-sum: uint,
    rating-count: uint,
    earnings: uint,
    registration-date: uint
  }
)

;; Passenger Registry
(define-map passengers
  { passenger: principal }
  {
    total-rides: uint,
    rating-sum: uint,
    rating-count: uint,
    total-spent: uint
  }
)

;; Ride Records
(define-map rides
  { ride-id: uint }
  {
    passenger: principal,
    driver: (optional principal),
    origin: (string-ascii 100),
    destination: (string-ascii 100),
    fare: uint,
    status: uint,
    request-time: uint,
    completion-time: (optional uint),
    escrow-amount: uint
  }
)

;; Ratings
(define-map ride-ratings
  { ride-id: uint }
  {
    passenger-rating: (optional uint),
    driver-rating: (optional uint),
    passenger-feedback: (optional (string-ascii 200)),
    driver-feedback: (optional (string-ascii 200))
  }
)

;; Disputes
(define-map disputes
  { dispute-id: uint }
  {
    ride-id: uint,
    filed-by: principal,
    reason: (string-ascii 200),
    status: (string-ascii 20),
    filed-at: uint,
    resolved-at: (optional uint)
  }
)

;; Read-only functions

(define-read-only (get-driver (driver principal))
  (map-get? drivers { driver: driver })
)

(define-read-only (get-passenger (passenger principal))
  (map-get? passengers { passenger: passenger })
)

(define-read-only (get-ride (ride-id uint))
  (map-get? rides { ride-id: ride-id })
)

(define-read-only (get-ride-rating (ride-id uint))
  (map-get? ride-ratings { ride-id: ride-id })
)

(define-read-only (get-dispute (dispute-id uint))
  (map-get? disputes { dispute-id: dispute-id })
)

(define-read-only (calculate-driver-rating (driver principal))
  (match (map-get? drivers { driver: driver })
    driver-data
      (if (> (get rating-count driver-data) u0)
        (ok (/ (get rating-sum driver-data) (get rating-count driver-data)))
        (ok u0)
      )
    err-not-found
  )
)

(define-read-only (calculate-passenger-rating (passenger principal))
  (match (map-get? passengers { passenger: passenger })
    passenger-data
      (if (> (get rating-count passenger-data) u0)
        (ok (/ (get rating-sum passenger-data) (get rating-count passenger-data)))
        (ok u0)
      )
    err-not-found
  )
)

;; Public functions

;; Register as a driver
(define-public (register-driver)
  (begin
    (asserts! (is-none (map-get? drivers { driver: tx-sender })) err-already-exists)
    
    (map-set drivers
      { driver: tx-sender }
      {
        active: true,
        total-rides: u0,
        rating-sum: u0,
        rating-count: u0,
        earnings: u0,
        registration-date: block-height
      }
    )
    (ok true)
  )
)

;; Update driver status
(define-public (update-driver-status (active bool))
  (let
    (
      (driver-data (unwrap! (map-get? drivers { driver: tx-sender }) err-not-found))
    )
    (map-set drivers
      { driver: tx-sender }
      (merge driver-data { active: active })
    )
    (ok true)
  )
)

;; Request a ride
(define-public (request-ride (origin (string-ascii 100)) (destination (string-ascii 100)) (fare uint))
  (let
    (
      (new-ride-id (+ (var-get ride-nonce) u1))
    )
    (asserts! (> fare u0) err-invalid-fare)
    (asserts! (> (len origin) u0) err-invalid-status)
    (asserts! (> (len destination) u0) err-invalid-status)
    
    ;; Initialize passenger if not exists
    (match (map-get? passengers { passenger: tx-sender })
      existing-passenger true
      (map-set passengers
        { passenger: tx-sender }
        {
          total-rides: u0,
          rating-sum: u0,
          rating-count: u0,
          total-spent: u0
        }
      )
    )
    
    ;; Create ride record
    (map-set rides
      { ride-id: new-ride-id }
      {
        passenger: tx-sender,
        driver: none,
        origin: origin,
        destination: destination,
        fare: fare,
        status: status-requested,
        request-time: block-height,
        completion-time: none,
        escrow-amount: fare
      }
    )
    
    (var-set ride-nonce new-ride-id)
    (ok new-ride-id)
  )
)

;; Accept a ride (driver)
(define-public (accept-ride (ride-id uint))
  (let
    (
      (ride (unwrap! (map-get? rides { ride-id: ride-id }) err-not-found))
      (driver-data (unwrap! (map-get? drivers { driver: tx-sender }) err-not-driver))
    )
    (asserts! (is-eq (get status ride) status-requested) err-invalid-status)
    (asserts! (get active driver-data) err-unauthorized)
    
    (map-set rides
      { ride-id: ride-id }
      (merge ride {
        driver: (some tx-sender),
        status: status-accepted
      })
    )
    
    (ok true)
  )
)

;; Start ride (driver)
(define-public (start-ride (ride-id uint))
  (let
    (
      (ride (unwrap! (map-get? rides { ride-id: ride-id }) err-not-found))
    )
    (asserts! (is-eq (some tx-sender) (get driver ride)) err-unauthorized)
    (asserts! (is-eq (get status ride) status-accepted) err-invalid-status)
    
    (map-set rides
      { ride-id: ride-id }
      (merge ride { status: status-in-progress })
    )
    
    (ok true)
  )
)

;; Complete ride (driver)
(define-public (complete-ride (ride-id uint))
  (let
    (
      (ride (unwrap! (map-get? rides { ride-id: ride-id }) err-not-found))
      (driver-data (unwrap! (map-get? drivers { driver: tx-sender }) err-not-driver))
      (passenger-data (unwrap! (map-get? passengers { passenger: (get passenger ride) }) err-not-found))
    )
    (asserts! (is-eq (some tx-sender) (get driver ride)) err-unauthorized)
    (asserts! (is-eq (get status ride) status-in-progress) err-invalid-status)
    
    ;; Update ride status
    (map-set rides
      { ride-id: ride-id }
      (merge ride {
        status: status-completed,
        completion-time: (some block-height)
      })
    )
    
    ;; Update driver stats
    (map-set drivers
      { driver: tx-sender }
      (merge driver-data {
        total-rides: (+ (get total-rides driver-data) u1),
        earnings: (+ (get earnings driver-data) (get fare ride))
      })
    )
    
    ;; Update passenger stats
    (map-set passengers
      { passenger: (get passenger ride) }
      (merge passenger-data {
        total-rides: (+ (get total-rides passenger-data) u1),
        total-spent: (+ (get total-spent passenger-data) (get fare ride))
      })
    )
    
    (ok true)
  )
)

;; Cancel ride
(define-public (cancel-ride (ride-id uint))
  (let
    (
      (ride (unwrap! (map-get? rides { ride-id: ride-id }) err-not-found))
    )
    ;; Can be cancelled by passenger or driver
    (asserts! 
      (or 
        (is-eq tx-sender (get passenger ride))
        (is-eq (some tx-sender) (get driver ride))
      )
      err-unauthorized
    )
    
    ;; Can only cancel if not completed
    (asserts! (< (get status ride) status-completed) err-invalid-status)
    
    (map-set rides
      { ride-id: ride-id }
      (merge ride { status: status-cancelled })
    )
    
    (ok true)
  )
)

;; Rate driver (passenger)
(define-public (rate-driver (ride-id uint) (rating uint) (feedback (string-ascii 200)))
  (let
    (
      (ride (unwrap! (map-get? rides { ride-id: ride-id }) err-not-found))
      (driver (unwrap! (get driver ride) err-not-found))
      (driver-data (unwrap! (map-get? drivers { driver: driver }) err-not-found))
      (existing-rating (default-to 
        { passenger-rating: none, driver-rating: none, passenger-feedback: none, driver-feedback: none }
        (map-get? ride-ratings { ride-id: ride-id })
      ))
    )
    (asserts! (is-eq tx-sender (get passenger ride)) err-unauthorized)
    (asserts! (is-eq (get status ride) status-completed) err-invalid-status)
    (asserts! (and (>= rating u1) (<= rating u5)) err-invalid-rating)
    
    ;; Update ride rating
    (map-set ride-ratings
      { ride-id: ride-id }
      (merge existing-rating {
        driver-rating: (some rating),
        passenger-feedback: (some feedback)
      })
    )
    
    ;; Update driver stats
    (map-set drivers
      { driver: driver }
      (merge driver-data {
        rating-sum: (+ (get rating-sum driver-data) rating),
        rating-count: (+ (get rating-count driver-data) u1)
      })
    )
    
    (ok true)
  )
)

;; Rate passenger (driver)
(define-public (rate-passenger (ride-id uint) (rating uint) (feedback (string-ascii 200)))
  (let
    (
      (ride (unwrap! (map-get? rides { ride-id: ride-id }) err-not-found))
      (passenger (get passenger ride))
      (passenger-data (unwrap! (map-get? passengers { passenger: passenger }) err-not-found))
      (existing-rating (default-to 
        { passenger-rating: none, driver-rating: none, passenger-feedback: none, driver-feedback: none }
        (map-get? ride-ratings { ride-id: ride-id })
      ))
    )
    (asserts! (is-eq (some tx-sender) (get driver ride)) err-unauthorized)
    (asserts! (is-eq (get status ride) status-completed) err-invalid-status)
    (asserts! (and (>= rating u1) (<= rating u5)) err-invalid-rating)
    
    ;; Update ride rating
    (map-set ride-ratings
      { ride-id: ride-id }
      (merge existing-rating {
        passenger-rating: (some rating),
        driver-feedback: (some feedback)
      })
    )
    
    ;; Update passenger stats
    (map-set passengers
      { passenger: passenger }
      (merge passenger-data {
        rating-sum: (+ (get rating-sum passenger-data) rating),
        rating-count: (+ (get rating-count passenger-data) u1)
      })
    )
    
    (ok true)
  )
)

;; File a dispute
(define-public (file-dispute (ride-id uint) (reason (string-ascii 200)))
  (let
    (
      (ride (unwrap! (map-get? rides { ride-id: ride-id }) err-not-found))
      (new-dispute-id (+ (var-get dispute-nonce) u1))
    )
    ;; Must be passenger or driver
    (asserts!
      (or
        (is-eq tx-sender (get passenger ride))
        (is-eq (some tx-sender) (get driver ride))
      )
      err-unauthorized
    )
    
    (map-set disputes
      { dispute-id: new-dispute-id }
      {
        ride-id: ride-id,
        filed-by: tx-sender,
        reason: reason,
        status: "pending",
        filed-at: block-height,
        resolved-at: none
      }
    )
    
    ;; Update ride status
    (map-set rides
      { ride-id: ride-id }
      (merge ride { status: status-disputed })
    )
    
    (var-set dispute-nonce new-dispute-id)
    (ok new-dispute-id)
  )
)

;; Resolve dispute (contract owner only)
(define-public (resolve-dispute (dispute-id uint) (resolution (string-ascii 20)))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute {
        status: resolution,
        resolved-at: (some block-height)
      })
    )
    
    (ok true)
  )
)


;; title: rideshare-network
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

