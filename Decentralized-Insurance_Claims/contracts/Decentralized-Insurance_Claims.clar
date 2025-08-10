;; Decentralized Insurance Claims Contract
;; A smart contract for managing insurance policies and claims

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-POLICY-NOT-FOUND (err u101))
(define-constant ERR-CLAIM-NOT-FOUND (err u102))
(define-constant ERR-INSUFFICIENT-BALANCE (err u103))
(define-constant ERR-POLICY-EXPIRED (err u104))
(define-constant ERR-CLAIM-ALREADY-EXISTS (err u105))
(define-constant ERR-CLAIM-ALREADY-PROCESSED (err u106))
(define-constant ERR-INVALID-AMOUNT (err u107))

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Policy status constants
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-EXPIRED u2)
(define-constant STATUS-CANCELLED u3)

;; Claim status constants
(define-constant CLAIM-PENDING u1)
(define-constant CLAIM-APPROVED u2)
(define-constant CLAIM-REJECTED u3)

;; Track current time/block using burn chain height
(define-data-var current-time uint u0)

;; Data structures
(define-map policies
  { policy-id: uint }
  {
    holder: principal,
    premium: uint,
    coverage-amount: uint,
    start-time: uint,
    end-time: uint,
    status: uint,
    policy-type: (string-ascii 50)
  }
)

(define-map claims
  { claim-id: uint }
  {
    policy-id: uint,
    claimant: principal,
    amount: uint,
    description: (string-ascii 500),
    submitted-at: uint,
    status: uint,
    processed-at: (optional uint),
    assessor: (optional principal)
  }
)

;; Policy to claim mapping to prevent duplicate claims
(define-map policy-claims
  { policy-id: uint }
  { claim-id: uint }
)

;; Contract balance for payouts
(define-data-var contract-balance uint u0)

;; Counters for IDs
(define-data-var next-policy-id uint u1)
(define-data-var next-claim-id uint u1)

;; Authorized assessors
(define-map assessors principal bool)

;; Policy holders list
(define-map policy-holders principal (list 100 uint))

;; Initialize contract with owner as first assessor
(map-set assessors CONTRACT-OWNER true)

;; Helper function to get current time using burn chain height
(define-private (get-current-time)
  (let ((burn-height (get-burn-block-info? header-hash (- burn-block-height u1))))
    (match burn-height
      hash burn-block-height
      u0)))

;; Update current time (can be called by anyone to sync)
(define-public (update-time)
  (let ((new-time (get-current-time)))
    (var-set current-time new-time)
    (ok new-time)))

;; Get stored current time
(define-read-only (get-time)
  (let ((stored-time (var-get current-time)))
    (if (is-eq stored-time u0)
      (get-current-time)
      stored-time)))

;; Admin functions

;; Add funds to the contract
(define-public (fund-contract (amount uint))
  (begin
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set contract-balance (+ (var-get contract-balance) amount))
    (ok amount)
  )
)

;; Add authorized assessor
(define-public (add-assessor (assessor principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set assessors assessor true)
    (ok true)
  )
)

;; Remove assessor
(define-public (remove-assessor (assessor principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-delete assessors assessor)
    (ok true)
  )
)

;; Policy management functions

;; Create a new insurance policy
(define-public (create-policy 
  (premium uint)
  (coverage-amount uint)
  (duration uint)
  (policy-type (string-ascii 50))
)
  (let
    (
      (policy-id (var-get next-policy-id))
      (policy-start-time (get-time))
      (end-time (+ policy-start-time duration))
    )
    (begin
      (asserts! (> premium u0) ERR-INVALID-AMOUNT)
      (asserts! (> coverage-amount u0) ERR-INVALID-AMOUNT)
      (asserts! (> duration u0) ERR-INVALID-AMOUNT)
      
      ;; Transfer premium to contract
      (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
      (var-set contract-balance (+ (var-get contract-balance) premium))
      
      ;; Create policy
      (map-set policies
        { policy-id: policy-id }
        {
          holder: tx-sender,
          premium: premium,
          coverage-amount: coverage-amount,
          start-time: policy-start-time,
          end-time: end-time,
          status: STATUS-ACTIVE,
          policy-type: policy-type
        }
      )
      
      ;; Update policy holder's list
      (let ((current-policies (default-to (list) (map-get? policy-holders tx-sender))))
        (map-set policy-holders tx-sender (unwrap! (as-max-len? (append current-policies policy-id) u100) ERR-INVALID-AMOUNT))
      )
      
      ;; Increment policy ID
      (var-set next-policy-id (+ policy-id u1))
      (ok policy-id)
    )
  )
)

;; Cancel policy (only by policy holder)
(define-public (cancel-policy (policy-id uint))
  (let
    (
      (policy (unwrap! (map-get? policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
    )
    (begin
      (asserts! (is-eq tx-sender (get holder policy)) ERR-NOT-AUTHORIZED)
      (asserts! (is-eq (get status policy) STATUS-ACTIVE) ERR-POLICY-EXPIRED)
      
      ;; Update policy status
      (map-set policies
        { policy-id: policy-id }
        (merge policy { status: STATUS-CANCELLED })
      )
      (ok true)
    )
  )
)

;; Claim management functions

;; Submit an insurance claim
(define-public (submit-claim 
  (policy-id uint)
  (amount uint)
  (description (string-ascii 500))
)
  (let
    (
      (policy (unwrap! (map-get? policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
      (claim-id (var-get next-claim-id))
      (claim-time (get-time))
    )
    (begin
      (asserts! (is-eq tx-sender (get holder policy)) ERR-NOT-AUTHORIZED)
      (asserts! (is-eq (get status policy) STATUS-ACTIVE) ERR-POLICY-EXPIRED)
      (asserts! (<= claim-time (get end-time policy)) ERR-POLICY-EXPIRED)
      (asserts! (<= amount (get coverage-amount policy)) ERR-INVALID-AMOUNT)
      (asserts! (> amount u0) ERR-INVALID-AMOUNT)
      
      ;; Check if claim already exists for this policy
      (asserts! (is-none (map-get? policy-claims { policy-id: policy-id })) ERR-CLAIM-ALREADY-EXISTS)
      
      ;; Create claim
      (map-set claims
        { claim-id: claim-id }
        {
          policy-id: policy-id,
          claimant: tx-sender,
          amount: amount,
          description: description,
          submitted-at: claim-time,
          status: CLAIM-PENDING,
          processed-at: none,
          assessor: none
        }
      )
      
      ;; Map policy to claim
      (map-set policy-claims { policy-id: policy-id } { claim-id: claim-id })
      
      (var-set next-claim-id (+ claim-id u1))
      (ok claim-id)
    )
  )
)

;; Process claim (approve or reject) - only by assessors
(define-public (process-claim (claim-id uint) (approve bool))
  (let
    (
      (claim (unwrap! (map-get? claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
      (policy (unwrap! (map-get? policies { policy-id: (get policy-id claim) }) ERR-POLICY-NOT-FOUND))
      (process-time (get-time))
    )
    (begin
      (asserts! (default-to false (map-get? assessors tx-sender)) ERR-NOT-AUTHORIZED)
      (asserts! (is-eq (get status claim) CLAIM-PENDING) ERR-CLAIM-ALREADY-PROCESSED)
      
      (if approve
        ;; Approve claim
        (begin
          (asserts! (>= (var-get contract-balance) (get amount claim)) ERR-INSUFFICIENT-BALANCE)
          
          ;; Transfer payout to claimant
          (try! (as-contract (stx-transfer? (get amount claim) tx-sender (get claimant claim))))
          (var-set contract-balance (- (var-get contract-balance) (get amount claim)))
          
          ;; Update claim status
          (map-set claims
            { claim-id: claim-id }
            (merge claim {
              status: CLAIM-APPROVED,
              processed-at: (some process-time),
              assessor: (some tx-sender)
            })
          )
          
          ;; Mark policy as expired after claim payout
          (map-set policies
            { policy-id: (get policy-id claim) }
            (merge policy { status: STATUS-EXPIRED })
          )
        )
        ;; Reject claim
        (map-set claims
          { claim-id: claim-id }
          (merge claim {
            status: CLAIM-REJECTED,
            processed-at: (some process-time),
            assessor: (some tx-sender)
          })
        )
      )
      (ok approve)
    )
  )
)

;; Emergency function to expire old policies
(define-public (expire-policy (policy-id uint))
  (let
    (
      (policy (unwrap! (map-get? policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
      (expire-time (get-time))
    )
    (begin
      (asserts! (> expire-time (get end-time policy)) ERR-POLICY-EXPIRED)
      (asserts! (is-eq (get status policy) STATUS-ACTIVE) ERR-POLICY-EXPIRED)
      
      (map-set policies
        { policy-id: policy-id }
        (merge policy { status: STATUS-EXPIRED })
      )
      (ok true)
    )
  )
)

;; Read-only functions

;; Get policy details
(define-read-only (get-policy (policy-id uint))
  (map-get? policies { policy-id: policy-id })
)

;; Get claim details
(define-read-only (get-claim (claim-id uint))
  (map-get? claims { claim-id: claim-id })
)

;; Get contract balance
(define-read-only (get-contract-balance)
  (var-get contract-balance)
)

;; Check if address is an assessor
(define-read-only (is-assessor (address principal))
  (default-to false (map-get? assessors address))
)

;; Get policies for a holder
(define-read-only (get-holder-policies (holder principal))
  (map-get? policy-holders holder)
)

;; Get claim by policy ID
(define-read-only (get-claim-by-policy (policy-id uint))
  (map-get? policy-claims { policy-id: policy-id })
)

;; Get next policy ID
(define-read-only (get-next-policy-id)
  (var-get next-policy-id)
)

;; Get next claim ID
(define-read-only (get-next-claim-id)
  (var-get next-claim-id)
)

;; Validate policy is active and not expired
(define-read-only (is-policy-valid (policy-id uint))
  (match (map-get? policies { policy-id: policy-id })
    policy (and 
             (is-eq (get status policy) STATUS-ACTIVE)
             (< (get-time) (get end-time policy)))
    false
  )
)

;; Check if policy has expired based on time
(define-read-only (is-policy-expired (policy-id uint))
  (match (map-get? policies { policy-id: policy-id })
    policy (> (get-time) (get end-time policy))
    false
  )
)