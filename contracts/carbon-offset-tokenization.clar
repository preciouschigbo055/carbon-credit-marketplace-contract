;; Carbon Offset Tokenization Smart Contract
;; This contract provides core functionality for carbon credit creation,
;; tokenization, and marketplace trading

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_OWNER_ONLY (err u100))
(define-constant ERR_INVALID_INPUT (err u101))
(define-constant ERR_NOT_FOUND (err u102))
(define-constant ERR_ALREADY_EXISTS (err u103))
(define-constant ERR_INSUFFICIENT_BALANCE (err u104))
(define-constant ERR_UNAUTHORIZED (err u105))
(define-constant ERR_INVALID_AMOUNT (err u106))
(define-constant ERR_CREDIT_RETIRED (err u107))
(define-constant ERR_INVALID_PRICE (err u108))

;; Data Variables
(define-data-var contract-admin principal tx-sender)
(define-data-var is-active bool true)
(define-data-var total-credits uint u0)
(define-data-var total-projects uint u0)
(define-data-var total-trades uint u0)

;; Data Maps
(define-map carbon-credits uint 
    {
        id: uint,
        project-id: uint,
        owner: principal,
        amount: uint,
        price-per-ton: uint,
        created-at: uint,
        status: (string-ascii 20),
        metadata: (string-ascii 200),
        verified: bool,
        retired: bool
    })

(define-map carbon-projects uint
    {
        id: uint,
        name: (string-ascii 100),
        developer: principal,
        location: (string-ascii 50),
        project-type: (string-ascii 30),
        total-credits: uint,
        credits-issued: uint,
        created-at: uint,
        verified: bool,
        active: bool
    })

(define-map trades uint
    {
        id: uint,
        credit-id: uint,
        seller: principal,
        buyer: principal,
        amount: uint,
        price-per-ton: uint,
        total-price: uint,
        timestamp: uint,
        completed: bool
    })

(define-map user-balances principal uint)
(define-map project-credits uint (list 50 uint))
(define-map authorized-verifiers principal bool)
(define-map marketplace-listings uint 
    {
        credit-id: uint,
        seller: principal,
        amount: uint,
        price-per-ton: uint,
        active: bool
    })

;; Public Functions

;; Authorize verifier
(define-public (authorize-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_OWNER_ONLY)
        (asserts! (var-get is-active) ERR_UNAUTHORIZED)
        (map-set authorized-verifiers verifier true)
        (print {event: "verifier-authorized", verifier: verifier})
        (ok true)
    )
)

;; Register carbon project
(define-public (register-project (name (string-ascii 100)) (location (string-ascii 50)) (project-type (string-ascii 30)) (max-credits uint))
    (let ((project-id (+ (var-get total-projects) u1)))
        (begin
            (asserts! (var-get is-active) ERR_UNAUTHORIZED)
            (asserts! (> (len name) u0) ERR_INVALID_INPUT)
            (asserts! (> max-credits u0) ERR_INVALID_INPUT)
            (map-set carbon-projects project-id {
                id: project-id,
                name: name,
                developer: tx-sender,
                location: location,
                project-type: project-type,
                total-credits: max-credits,
                credits-issued: u0,
                created-at: block-height,
                verified: false,
                active: true
            })
            (map-set project-credits project-id (list))
            (var-set total-projects project-id)
            (print {event: "project-registered", id: project-id, name: name, developer: tx-sender})
            (ok project-id)
        )
    )
)

;; Issue carbon credits
(define-public (issue-credits (project-id uint) (amount uint) (price-per-ton uint) (metadata (string-ascii 200)))
    (let (
        (credit-id (+ (var-get total-credits) u1))
        (project (unwrap! (map-get? carbon-projects project-id) ERR_NOT_FOUND))
    )
        (begin
            (asserts! (var-get is-active) ERR_UNAUTHORIZED)
            (asserts! (is-eq tx-sender (get developer project)) ERR_UNAUTHORIZED)
            (asserts! (get verified project) ERR_UNAUTHORIZED)
            (asserts! (get active project) ERR_UNAUTHORIZED)
            (asserts! (> amount u0) ERR_INVALID_INPUT)
            (asserts! (<= (+ (get credits-issued project) amount) (get total-credits project)) ERR_INVALID_AMOUNT)
            (map-set carbon-credits credit-id {
                id: credit-id,
                project-id: project-id,
                owner: tx-sender,
                amount: amount,
                price-per-ton: price-per-ton,
                created-at: block-height,
                status: "active",
                metadata: metadata,
                verified: false,
                retired: false
            })
            (map-set carbon-projects project-id (merge project {
                credits-issued: (+ (get credits-issued project) amount)
            }))
            (let ((current-credits (default-to (list) (map-get? project-credits project-id))))
                (map-set project-credits project-id 
                    (unwrap! (as-max-len? (append current-credits credit-id) u50) ERR_INVALID_INPUT))
            )
            (map-set user-balances tx-sender (+ (default-to u0 (map-get? user-balances tx-sender)) amount))
            (var-set total-credits credit-id)
            (print {event: "credits-issued", id: credit-id, project-id: project-id, amount: amount})
            (ok credit-id)
        )
    )
)

;; Transfer carbon credits
(define-public (transfer-credits (credit-id uint) (recipient principal) (amount uint))
    (let ((credit (unwrap! (map-get? carbon-credits credit-id) ERR_NOT_FOUND)))
        (begin
            (asserts! (var-get is-active) ERR_UNAUTHORIZED)
            (asserts! (is-eq tx-sender (get owner credit)) ERR_UNAUTHORIZED)
            (asserts! (not (get retired credit)) ERR_CREDIT_RETIRED)
            (asserts! (>= (get amount credit) amount) ERR_INSUFFICIENT_BALANCE)
            (asserts! (> amount u0) ERR_INVALID_INPUT)
            
            (if (is-eq amount (get amount credit))
                ;; Transfer entire credit
                (map-set carbon-credits credit-id (merge credit {owner: recipient}))
                ;; Split credit - create new credit for recipient
                (let ((new-credit-id (+ (var-get total-credits) u1)))
                    (begin
                        (map-set carbon-credits credit-id (merge credit {amount: (- (get amount credit) amount)}))
                        (map-set carbon-credits new-credit-id (merge credit {
                            id: new-credit-id,
                            owner: recipient,
                            amount: amount
                        }))
                        (var-set total-credits new-credit-id)
                    )
                )
            )
            
            ;; Update balances
            (map-set user-balances tx-sender (- (default-to u0 (map-get? user-balances tx-sender)) amount))
            (map-set user-balances recipient (+ (default-to u0 (map-get? user-balances recipient)) amount))
            
            (print {event: "credits-transferred", credit-id: credit-id, from: tx-sender, to: recipient, amount: amount})
            (ok true)
        )
    )
)

;; List credits for sale
(define-public (list-for-sale (credit-id uint) (amount uint) (price-per-ton uint))
    (let ((credit (unwrap! (map-get? carbon-credits credit-id) ERR_NOT_FOUND)))
        (begin
            (asserts! (var-get is-active) ERR_UNAUTHORIZED)
            (asserts! (is-eq tx-sender (get owner credit)) ERR_UNAUTHORIZED)
            (asserts! (not (get retired credit)) ERR_CREDIT_RETIRED)
            (asserts! (>= (get amount credit) amount) ERR_INSUFFICIENT_BALANCE)
            (asserts! (> price-per-ton u0) ERR_INVALID_PRICE)
            (map-set marketplace-listings credit-id {
                credit-id: credit-id,
                seller: tx-sender,
                amount: amount,
                price-per-ton: price-per-ton,
                active: true
            })
            (print {event: "credits-listed", credit-id: credit-id, amount: amount, price: price-per-ton})
            (ok true)
        )
    )
)

;; Purchase credits from marketplace
(define-public (purchase-credits (credit-id uint) (amount uint))
    (let (
        (listing (unwrap! (map-get? marketplace-listings credit-id) ERR_NOT_FOUND))
        (credit (unwrap! (map-get? carbon-credits credit-id) ERR_NOT_FOUND))
        (trade-id (+ (var-get total-trades) u1))
        (total-price (* amount (get price-per-ton listing)))
    )
        (begin
            (asserts! (var-get is-active) ERR_UNAUTHORIZED)
            (asserts! (get active listing) ERR_UNAUTHORIZED)
            (asserts! (>= (get amount listing) amount) ERR_INSUFFICIENT_BALANCE)
            (asserts! (> amount u0) ERR_INVALID_INPUT)
            
            ;; Record trade
            (map-set trades trade-id {
                id: trade-id,
                credit-id: credit-id,
                seller: (get seller listing),
                buyer: tx-sender,
                amount: amount,
                price-per-ton: (get price-per-ton listing),
                total-price: total-price,
                timestamp: block-height,
                completed: true
            })
            
            ;; Transfer ownership
            (try! (transfer-credits credit-id tx-sender amount))
            
            ;; Update listing
            (if (is-eq amount (get amount listing))
                (map-set marketplace-listings credit-id (merge listing {active: false}))
                (map-set marketplace-listings credit-id (merge listing {
                    amount: (- (get amount listing) amount)
                }))
            )
            
            (var-set total-trades trade-id)
            (print {event: "credits-purchased", trade-id: trade-id, buyer: tx-sender, amount: amount})
            (ok trade-id)
        )
    )
)

;; Retire carbon credits
(define-public (retire-credits (credit-id uint) (amount uint))
    (let ((credit (unwrap! (map-get? carbon-credits credit-id) ERR_NOT_FOUND)))
        (begin
            (asserts! (var-get is-active) ERR_UNAUTHORIZED)
            (asserts! (is-eq tx-sender (get owner credit)) ERR_UNAUTHORIZED)
            (asserts! (not (get retired credit)) ERR_CREDIT_RETIRED)
            (asserts! (>= (get amount credit) amount) ERR_INSUFFICIENT_BALANCE)
            
            (if (is-eq amount (get amount credit))
                (map-set carbon-credits credit-id (merge credit {retired: true, status: "retired"}))
                (let ((new-credit-id (+ (var-get total-credits) u1)))
                    (begin
                        (map-set carbon-credits credit-id (merge credit {amount: (- (get amount credit) amount)}))
                        (map-set carbon-credits new-credit-id (merge credit {
                            id: new-credit-id,
                            amount: amount,
                            retired: true,
                            status: "retired"
                        }))
                        (var-set total-credits new-credit-id)
                    )
                )
            )
            
            (map-set user-balances tx-sender (- (default-to u0 (map-get? user-balances tx-sender)) amount))
            (print {event: "credits-retired", credit-id: credit-id, owner: tx-sender, amount: amount})
            (ok true)
        )
    )
)

;; Verify project
(define-public (verify-project (project-id uint))
    (let ((project (unwrap! (map-get? carbon-projects project-id) ERR_NOT_FOUND)))
        (begin
            (asserts! (default-to false (map-get? authorized-verifiers tx-sender)) ERR_UNAUTHORIZED)
            (asserts! (var-get is-active) ERR_UNAUTHORIZED)
            (map-set carbon-projects project-id (merge project {verified: true}))
            (print {event: "project-verified", project-id: project-id})
            (ok true)
        )
    )
)

;; Admin functions
(define-public (toggle-active)
    (begin
        (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_OWNER_ONLY)
        (var-set is-active (not (var-get is-active)))
        (ok (var-get is-active))
    )
)

;; Read-only functions

(define-read-only (get-carbon-credit (credit-id uint))
    (map-get? carbon-credits credit-id)
)

(define-read-only (get-project (project-id uint))
    (map-get? carbon-projects project-id)
)

(define-read-only (get-user-balance (user principal))
    (default-to u0 (map-get? user-balances user))
)

(define-read-only (get-marketplace-listing (credit-id uint))
    (map-get? marketplace-listings credit-id)
)

(define-read-only (get-trade (trade-id uint))
    (map-get? trades trade-id)
)

(define-read-only (get-contract-stats)
    {
        total-credits: (var-get total-credits),
        total-projects: (var-get total-projects),
        total-trades: (var-get total-trades),
        is-active: (var-get is-active)
    }
)


;; title: carbon-offset-tokenization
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

