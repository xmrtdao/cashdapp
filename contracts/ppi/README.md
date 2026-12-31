# XMRT Purchasing Power Index (PPI) contracts — research prototype

This isolated Foundry project contains:
- `PPIRegistry`: quorum-signed, EIP-712, versioned index publications.
- `IndexLinkedBenefit`: deterministic index-adjusted benefit-limit calculator with floor, cap and freshness checks.

This is **not** an escrow, insurer, claims adjudicator, oracle truth machine or production financial product. It does not custody funds or execute payments. Signatures prove publisher authorization, not data truth; a source-set hash proves commitment, not accuracy.

The registry owner controls publisher membership and threshold. Production requires governed key management, independent data providers, transparent methodology and revisions, challenge/dispute handling, security audits, and legal/actuarial review. The next financial layer must separately prove funding and define claim eligibility and appeal rights.

Run tests with Foundry: `forge test -vv`. Tests use Foundry cheatcodes directly and have no forge-std or OpenZeppelin dependency.

Index values use the scale specified by the methodology (tests use 1e8). Benefit amounts use the smallest unit of the accounting asset (tests use 6 decimals); token decimals are not inferred.

Publishers sign EIP-712 typed data under domain `XMRT PPI Registry`, version `1`, current chain ID and registry address. Signatures must be 65-byte low-s ECDSA signatures, supplied in strictly ascending signer-address order.
