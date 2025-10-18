;; WorkSure Milestone Checkpoints
;; Deadline-driven milestone management with auto-release on client approval delays

(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-INVALID-STATE (err u400))
(define-constant ERR-DEADLINE-ACTIVE (err u405))
(define-constant ERR-DISPUTED (err u406))

;; Milestone states
(define-constant CHECKPOINT-PENDING u1)
(define-constant CHECKPOINT-SUBMITTED u2)
(define-constant CHECKPOINT-APPROVED u3)
(define-constant CHECKPOINT-AUTO-RELEASED u4)

;; Milestone checkpoint data
(define-map checkpoints
  { project-id: uint, checkpoint-id: uint }
  {
    title: (string-ascii 128),
    amount: uint,
    state: uint,
    submitted-at: uint,
    deadline-blocks: uint,
    auto-release-triggered: bool,
    dispute-filed: bool
  }
)

;; Track approvals per checkpoint
(define-map checkpoint-approvals
  { project-id: uint, checkpoint-id: uint }
  {
    client-approved: bool,
    freelancer-approved: bool,
    approved-at: uint
  }
)

;; Auto-release tracking
(define-map auto-release-queue
  { project-id: uint, checkpoint-id: uint }
  {
    release-at-block: uint,
    amount: uint,
    freelancer: principal
  }
)

;; Read-only functions
(define-read-only (get-checkpoint (project-id uint) (checkpoint-id uint))
  (map-get? checkpoints { project-id: project-id, checkpoint-id: checkpoint-id })
)

(define-read-only (get-checkpoint-approval (project-id uint) (checkpoint-id uint))
  (map-get? checkpoint-approvals { project-id: project-id, checkpoint-id: checkpoint-id })
)

(define-read-only (get-auto-release-info (project-id uint) (checkpoint-id uint))
  (map-get? auto-release-queue { project-id: project-id, checkpoint-id: checkpoint-id })
)

(define-read-only (is-deadline-passed (project-id uint) (checkpoint-id uint))
  (match (map-get? checkpoints { project-id: project-id, checkpoint-id: checkpoint-id })
    checkpoint
    (let ((submitted (get submitted-at checkpoint))
          (deadline (get deadline-blocks checkpoint)))
      (if (> submitted u0)
        (>= stacks-block-height (+ submitted deadline))
        false))
    false)
)

(define-read-only (can-auto-release (project-id uint) (checkpoint-id uint))
  (match (map-get? checkpoints { project-id: project-id, checkpoint-id: checkpoint-id })
    checkpoint
    (and (is-deadline-passed project-id checkpoint-id)
         (not (get dispute-filed checkpoint))
         (is-eq (get state checkpoint) CHECKPOINT-SUBMITTED))
    false)
)

;; Public functions

;; Create checkpoint
(define-public (create-checkpoint (project-id uint) (checkpoint-id uint) (title (string-ascii 128)) (amount uint) (deadline-blocks uint))
  (begin
    (asserts! (> amount u0) ERR-INVALID-STATE)
    (asserts! (> deadline-blocks u0) ERR-INVALID-STATE)
    
    (map-set checkpoints
      { project-id: project-id, checkpoint-id: checkpoint-id }
      {
        title: title,
        amount: amount,
        state: CHECKPOINT-PENDING,
        submitted-at: u0,
        deadline-blocks: deadline-blocks,
        auto-release-triggered: false,
        dispute-filed: false
      })
    
    (ok checkpoint-id)
  )
)

;; Submit checkpoint (freelancer marks work as complete)
(define-public (submit-checkpoint (project-id uint) (checkpoint-id uint))
  (match (map-get? checkpoints { project-id: project-id, checkpoint-id: checkpoint-id })
    checkpoint
    (begin
      (asserts! (is-eq (get state checkpoint) CHECKPOINT-PENDING) ERR-INVALID-STATE)
      
      (map-set checkpoints
        { project-id: project-id, checkpoint-id: checkpoint-id }
        (merge checkpoint {
          state: CHECKPOINT-SUBMITTED,
          submitted-at: stacks-block-height
        }))
      
      ;; Queue auto-release
      (map-set auto-release-queue
        { project-id: project-id, checkpoint-id: checkpoint-id }
        {
          release-at-block: (+ stacks-block-height (get deadline-blocks checkpoint)),
          amount: (get amount checkpoint),
          freelancer: tx-sender
        })
      
      (ok true))
    ERR-NOT-FOUND
  )
)

;; Approve checkpoint (client approves work)
(define-public (approve-checkpoint (project-id uint) (checkpoint-id uint))
  (match (map-get? checkpoints { project-id: project-id, checkpoint-id: checkpoint-id })
    checkpoint
    (begin
      (asserts! (is-eq (get state checkpoint) CHECKPOINT-SUBMITTED) ERR-INVALID-STATE)
      (asserts! (not (get dispute-filed checkpoint)) ERR-DISPUTED)
      
      (map-set checkpoint-approvals
        { project-id: project-id, checkpoint-id: checkpoint-id }
        {
          client-approved: true,
          freelancer-approved: true,
          approved-at: stacks-block-height
        })
      
      (map-set checkpoints
        { project-id: project-id, checkpoint-id: checkpoint-id }
        (merge checkpoint {
          state: CHECKPOINT-APPROVED
        }))
      
      (ok true))
    ERR-NOT-FOUND
  )
)

;; File dispute on checkpoint
(define-public (file-dispute (project-id uint) (checkpoint-id uint))
  (match (map-get? checkpoints { project-id: project-id, checkpoint-id: checkpoint-id })
    checkpoint
    (begin
      (asserts! (is-eq (get state checkpoint) CHECKPOINT-SUBMITTED) ERR-INVALID-STATE)
      (asserts! (not (get auto-release-triggered checkpoint)) ERR-DEADLINE-ACTIVE)
      
      (map-set checkpoints
        { project-id: project-id, checkpoint-id: checkpoint-id }
        (merge checkpoint {
          dispute-filed: true
        }))
      
      (ok true))
    ERR-NOT-FOUND
  )
)

;; Auto-release milestone if deadline passed
(define-public (trigger-auto-release (project-id uint) (checkpoint-id uint) (freelancer principal))
  (match (map-get? checkpoints { project-id: project-id, checkpoint-id: checkpoint-id })
    checkpoint
    (begin
      (asserts! (can-auto-release project-id checkpoint-id) ERR-INVALID-STATE)
      
      (map-set checkpoints
        { project-id: project-id, checkpoint-id: checkpoint-id }
        (merge checkpoint {
          state: CHECKPOINT-AUTO-RELEASED,
          auto-release-triggered: true
        }))
      
      (ok {
        checkpoint-id: checkpoint-id,
        amount: (get amount checkpoint),
        freelancer: freelancer,
        reason: "auto-released-on-deadline"
      }))
    ERR-NOT-FOUND
  )
)

;; Reject checkpoint and reset
(define-public (reject-checkpoint (project-id uint) (checkpoint-id uint))
  (match (map-get? checkpoints { project-id: project-id, checkpoint-id: checkpoint-id })
    checkpoint
    (begin
      (asserts! (is-eq (get state checkpoint) CHECKPOINT-SUBMITTED) ERR-INVALID-STATE)
      
      (map-set checkpoints
        { project-id: project-id, checkpoint-id: checkpoint-id }
        (merge checkpoint {
          state: CHECKPOINT-PENDING,
          submitted-at: u0
        }))
      
      (map-delete auto-release-queue { project-id: project-id, checkpoint-id: checkpoint-id })
      
      (ok true))
    ERR-NOT-FOUND
  )
)

;; Resolve dispute and approve
(define-public (resolve-dispute (project-id uint) (checkpoint-id uint) (approved bool))
  (match (map-get? checkpoints { project-id: project-id, checkpoint-id: checkpoint-id })
    checkpoint
    (begin
      (asserts! (get dispute-filed checkpoint) ERR-INVALID-STATE)
      
      (if approved
        (map-set checkpoints
          { project-id: project-id, checkpoint-id: checkpoint-id }
          (merge checkpoint {
            state: CHECKPOINT-APPROVED,
            dispute-filed: false
          }))
        (map-set checkpoints
          { project-id: project-id, checkpoint-id: checkpoint-id }
          (merge checkpoint {
            state: CHECKPOINT-PENDING,
            submitted-at: u0,
            dispute-filed: false
          })))
      
      (ok approved))
    ERR-NOT-FOUND
  )
)