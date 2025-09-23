# WorkSure

Smart contract escrow for freelance projects on Stacks blockchain.

## Features

- **Secure Escrow**: Funds locked in smart contract until milestones completed
- **Milestone Payments**: Break projects into smaller, manageable payments  
- **Mutual Approval**: Both parties must approve before fund release
- **Auto-Release**: Funds release automatically after deadline if no disputes
- **Dispute Protection**: Either party can flag disputes to prevent auto-release

## How It Works

1. **Client creates project** with total amount and milestone count
2. **Funds locked** in smart contract escrow  
3. **Freelancer completes** milestones and submits for approval
4. **Client approves** completed work
5. **Funds released** automatically when both parties approve
6. **Auto-release** after deadline if client doesn't respond

## Usage

### Create Project
```clarity
(contract-call? .escrow create-project 'SP123... u1000000 u3 u1000) 
;; freelancer, amount (1 STX), 3 milestones, block 1000 deadline
```

### Set Milestone Amount
```clarity
(contract-call? .escrow set-milestone u1 u1 u300000)
;; project 1, milestone 1, 0.3 STX
```

### Start Project
```clarity
(contract-call? .escrow start-project u1)
```

### Submit Work (Freelancer)
```clarity
(contract-call? .escrow submit-milestone u1 u1)
```

### Approve Work (Client) 
```clarity
(contract-call? .escrow approve-milestone u1 u1)
```

### Check Project Status
```clarity
(contract-call? .escrow get-project u1)
(contract-call? .escrow get-milestone u1 u1)
```

## Project States

- `1` - Funded (escrow loaded, awaiting start)
- `2` - In Progress (active development)  
- `3` - Completed (all milestones finished)
- `4` - Disputed (conflict resolution needed)

## Development

```bash
git clone https://github.com/your-org/worksure
cd worksure
clarinet test
clarinet deploy --devnet
```

## Real World Benefits

- **Eliminates payment disputes** between freelancers and clients
- **Reduces risk** for both parties through escrow protection
- **Automates payments** reducing manual overhead
- **Creates trust** through transparent, immutable contracts
- **Enables global freelancing** without traditional payment barriers

## License

MIT
