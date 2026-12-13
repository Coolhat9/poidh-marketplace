# poidh NFT marketplace (unofficial)

Fixed-price escrow marketplace for the six poidh NFT collections on Arbitrum, Base and Ethereum.

**Status: work in progress. Not deployed, not audited. Do not send funds or NFTs.**

- `src/PoidhMarketplace.sol`: no owner, no admin, no fee, no proxy, pull payments, ERC2981 royalties
- `test/`: unit, fuzz and fork tests
- `script/Deploy.s.sol`: deployment for each network
- `web/index.html`: design preview of the frontend (sample data)

## Test

    git clone --depth 1 --branch v1.9.7 https://github.com/foundry-rs/forge-std lib/forge-std
    forge test -vvv

Licensed under MIT.
