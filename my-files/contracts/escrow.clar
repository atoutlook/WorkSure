;; WorkSure Escrow Contract
;; Smart contract-based escrow for freelance projects

(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-INVALID-STATE (err u400))
(define-constant ERR-INSUFFICIENT-FUNDS (err u402))

;; Project states
(define-constant STATE-FUNDED u1)
(define-constant STATE-IN-PROGRESS u2)
(define-constant STATE-COMPLETED u3)
(define-constant STATE-DISPUTED u4)

;; Project data structure
(define-map projects 
  uint 
  {
    client: principal,
    freelancer: principal,
    amount: uint,
    state: uint,
    milestone-count: uint,
    completed-milestones: uint,
    deadline: uint,
    created-at: uint
  }
)

;; Milestone tracking
(define-map milestones
  { project-id: uint, milestone-id: uint }
  {
    amount: uint,
    completed: bool,
    approved-by-client: bool,
    approved-by-freelancer: bool
  }
)

(define-data-var next-project-id uint u1)

;; Get project details
(define-read-only (get-project (project-id uint))
  (map-get? projects project-id)
)

;; Get milestone details
(define-read-only (get-milestone (project-id uint) (milestone-id uint))
  (map-get? milestones { project-id: project-id, milestone-id: milestone-id })
)

;; Create new project with escrow
(define-public (create-project 
  (freelancer principal) 
  (amount uint) 
  (milestone-count uint) 
  (deadline uint))
  (let ((project-id (var-get next-project-id)))
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (map-set projects project-id {
      client: tx-sender,
      freelancer: freelancer,
      amount: amount,
      state: STATE-FUNDED,
      milestone-count: milestone-count,
      completed-milestones: u0,
      deadline: deadline,
      created-at: stacks-block-height
    })
    (var-set next-project-id (+ project-id u1))
    (ok project-id)
  )
)

;; Set milestone amount (only client during setup)
(define-public (set-milestone (project-id uint) (milestone-id uint) (amount uint))
  (match (get-project project-id)
    project
    (begin
      (asserts! (is-eq tx-sender (get client project)) ERR-UNAUTHORIZED)
      (asserts! (is-eq (get state project) STATE-FUNDED) ERR-INVALID-STATE)
      (map-set milestones 
        { project-id: project-id, milestone-id: milestone-id }
        {
          amount: amount,
          completed: false,
          approved-by-client: false,
          approved-by-freelancer: false
        })
      (ok true))
    ERR-NOT-FOUND
  )
)

;; Start project (move to in-progress)
(define-public (start-project (project-id uint))
  (match (get-project project-id)
    project
    (begin
      (asserts! (is-eq tx-sender (get client project)) ERR-UNAUTHORIZED)
      (asserts! (is-eq (get state project) STATE-FUNDED) ERR-INVALID-STATE)
      (map-set projects project-id (merge project { state: STATE-IN-PROGRESS }))
      (ok true))
    ERR-NOT-FOUND
  )
)

;; Submit milestone completion (freelancer)
(define-public (submit-milestone (project-id uint) (milestone-id uint))
  (match (get-project project-id)
    project
    (match (get-milestone project-id milestone-id)
      milestone
      (begin
        (asserts! (is-eq tx-sender (get freelancer project)) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get state project) STATE-IN-PROGRESS) ERR-INVALID-STATE)
        (map-set milestones 
          { project-id: project-id, milestone-id: milestone-id }
          (merge milestone { 
            completed: true,
            approved-by-freelancer: true 
          }))
        (ok true))
      ERR-NOT-FOUND)
    ERR-NOT-FOUND
  )
)

;; Approve milestone (client)
(define-public (approve-milestone (project-id uint) (milestone-id uint))
  (match (get-project project-id)
    project
    (match (get-milestone project-id milestone-id)
      milestone
      (begin
        (asserts! (is-eq tx-sender (get client project)) ERR-UNAUTHORIZED)
        (asserts! (get completed milestone) ERR-INVALID-STATE)
        (map-set milestones 
          { project-id: project-id, milestone-id: milestone-id }
          (merge milestone { approved-by-client: true }))
        ;; Auto-release funds if both parties approve
        (if (get approved-by-freelancer milestone)
          (begin 
            (try! (release-milestone-funds project-id milestone-id))
            (ok true))
          (ok true)))
      ERR-NOT-FOUND)
    ERR-NOT-FOUND
  )
)

;; Release milestone funds
(define-private (release-milestone-funds (project-id uint) (milestone-id uint))
  (match (get-project project-id)
    project
    (match (get-milestone project-id milestone-id)
      milestone
      (let ((amount (get amount milestone))
            (freelancer (get freelancer project)))
        (asserts! (and (get approved-by-client milestone) 
                      (get approved-by-freelancer milestone)) ERR-UNAUTHORIZED)
        (try! (as-contract (stx-transfer? amount tx-sender freelancer)))
        ;; Update project completed milestones
        (map-set projects project-id 
          (merge project { 
            completed-milestones: (+ (get completed-milestones project) u1)
          }))
        ;; Check if all milestones completed
        (if (is-eq (+ (get completed-milestones project) u1) (get milestone-count project))
          (map-set projects project-id (merge project { state: STATE-COMPLETED }))
          true)
        (ok amount))
      ERR-NOT-FOUND)
    ERR-NOT-FOUND
  )
)

;; Auto-release after deadline (if no disputes)
(define-public (auto-release-milestone (project-id uint) (milestone-id uint))
  (match (get-project project-id)
    project
    (match (get-milestone project-id milestone-id)
      milestone
      (begin
        (asserts! (get completed milestone) ERR-INVALID-STATE)
        (asserts! (get approved-by-freelancer milestone) ERR-INVALID-STATE)
        (asserts! (>= stacks-block-height (+ (get deadline project) u144)) ERR-INVALID-STATE) ;; 1 day buffer
        (asserts! (not (is-eq (get state project) STATE-DISPUTED)) ERR-INVALID-STATE)
        ;; Force approve and release
        (map-set milestones 
          { project-id: project-id, milestone-id: milestone-id }
          (merge milestone { approved-by-client: true }))
        (try! (release-milestone-funds project-id milestone-id))
        (ok true))
      ERR-NOT-FOUND)
    ERR-NOT-FOUND
  )
)

;; Dispute project
(define-public (dispute-project (project-id uint))
  (match (get-project project-id)
    project
    (begin
      (asserts! (or (is-eq tx-sender (get client project)) 
                   (is-eq tx-sender (get freelancer project))) ERR-UNAUTHORIZED)
      (map-set projects project-id (merge project { state: STATE-DISPUTED }))
      (ok true))
    ERR-NOT-FOUND
  )
)

;; Emergency refund (only if project never started)
(define-public (refund-project (project-id uint))
  (match (get-project project-id)
    project
    (begin
      (asserts! (is-eq tx-sender (get client project)) ERR-UNAUTHORIZED)
      (asserts! (is-eq (get state project) STATE-FUNDED) ERR-INVALID-STATE)
      (try! (as-contract (stx-transfer? (get amount project) tx-sender (get client project))))
      (map-delete projects project-id)
      (ok (get amount project)))
    ERR-NOT-FOUND
  )
)