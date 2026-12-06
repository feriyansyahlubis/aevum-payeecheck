// PayeeCheck configuration — all values are public testnet info.
// Fill in REGISTRY_ADDRESS / CHECKOUT_ADDRESS after deploying (see README).
// NEVER put a private key in this file.
window.PAYEECHECK_CONFIG = {
  chainId: 44005,
  chainName: "QDay Aevum Testnet",
  rpcUrl: "https://rpc-test.qday.info",
  explorerUrl: "https://explorer-test.qday.info",
  tusd8Address: "0x456569838f1d43009A91ebA4263147Afd7233483",
  tusd8Decimals: 6,
  registryAddress: "0x0000000000000000000000000000000000000000", // TODO: fill after deploy
  checkoutAddress: "0x0000000000000000000000000000000000000000", // TODO: fill after deploy
  relayerUrl: "", // TODO: e.g. "http://localhost:3000/relay" — leave empty to disable gasless UI
};
