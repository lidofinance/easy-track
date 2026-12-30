"""Deploys LidoLendPreseeder, which the LidoLendActivateMarket factory requires. Set:

  LIDO_LEND_ARTIFACTS_DIR - Lido Lend deployment directory containing protocol.toml

The constructor arguments are the Lido Lend core from protocol.toml, the EasyTrack EVMScriptExecutor
(EXECUTOR_ROLE) and the Lido DAO Agent (DEFAULT_ADMIN_ROLE and ERC20_RECOVERER).

deploy_lido_lend_factories.py deploys the Preseeder with the same code when ActivateMarket is selected and
LIDO_LEND_PRESEEDER is not set, so run this script only to deploy the Preseeder on its own. Fund the
Preseeder with the loan tokens before the activation motion.
"""

import json
import os

from brownie import chain, interface, network, web3, LidoLendPreseeder

from utils import lido, log
from utils.deployed_easy_track import addresses as easy_track_addresses
from utils.lido_lend_artifacts import load_lido_lend_artifacts
from utils.config import (
    get_is_live,
    get_deployer_account,
    prompt_bool,
    get_network_name,
)


def easy_track_executor(network_name):
    easy_track = easy_track_addresses(network_name)
    return interface.IEasyTrack(easy_track.easy_track).evmScriptExecutor()


def preseeder_constructor_args(core, executor, network_name):
    "Constructor args in the contract's order: Lido Lend core, EVMScriptExecutor, recoverer (Lido DAO Agent)."
    agent = lido.addresses(network=network_name).aragon.agent
    return [web3.to_checksum_address(str(address)) for address in (core, executor, agent)]


def deploy_lido_lend_preseeder(constructor_args, tx_params):
    "Deploy the Preseeder and return its deployed-{network}.json entry and instance."
    instance = LidoLendPreseeder.deploy(*constructor_args, tx_params)
    name = LidoLendPreseeder._name
    artifacts = {
        name: {
            "contract": name,
            "address": instance.address,
            "constructorArgs": constructor_args,
            "txHash": instance.tx.txid,
        }
    }
    log.ok(f"Deployed {name}", instance.address)
    return artifacts, instance


def save_deployment(network_name, entries):
    "Add entries to deployed-{network}.json, keeping the entries of other deployments."
    artifacts_path = f"deployed-{network_name}.json"
    try:
        with open(artifacts_path, "r") as previous_artifacts_file:
            artifacts = json.load(previous_artifacts_file)
    except FileNotFoundError:
        artifacts = {}

    artifacts.update(entries)

    with open(artifacts_path, "w") as artifacts_file:
        json.dump(artifacts, artifacts_file, indent=4)
    log.ok("Deployment artifacts saved to", artifacts_path)


def _read_core(expected_executor):
    artifacts_dir = os.environ.get("LIDO_LEND_ARTIFACTS_DIR")
    if not artifacts_dir:
        raise EnvironmentError("Please set LIDO_LEND_ARTIFACTS_DIR env variable")

    deployment = load_lido_lend_artifacts(artifacts_dir, require_markets=False)
    artifact_chain_id = int(deployment["metadata"]["chain_id"])
    if artifact_chain_id != chain.id:
        raise ValueError(f"artifact chain id {artifact_chain_id} does not match connected chain id {chain.id}")

    protocol = deployment["protocol"]["protocol"]
    if str(protocol["evm_script_executor"]).lower() != str(expected_executor).lower():
        raise ValueError(
            "protocol artifact executor does not match EasyTrack evmScriptExecutor: "
            f"{protocol['evm_script_executor']} != {expected_executor}"
        )
    return protocol["core"]


def main():
    network_name = get_network_name()
    executor = easy_track_executor(network_name)
    constructor_args = preseeder_constructor_args(_read_core(executor), executor, network_name)
    deployer = get_deployer_account(get_is_live(), network=network_name)

    log.br()
    log.nb("Current network", network.show_active(), color_hl=log.color_magenta)
    log.ok("chain id", chain.id)
    log.ok("Deployer", deployer)
    log.br()
    log.ok("Lido Lend core", constructor_args[0])
    log.ok("EVMScriptExecutor", constructor_args[1])
    log.ok("Recoverer (Lido DAO Agent)", constructor_args[2])
    log.br()

    print("Proceed? [yes/no]: ")
    if not prompt_bool():
        log.nb("Aborting")
        return

    tx_params = {"from": deployer}
    if get_is_live():
        tx_params["priority_fee"] = "2 gwei"
        tx_params["max_fee"] = "300 gwei"

    artifacts, instance = deploy_lido_lend_preseeder(constructor_args, tx_params)

    if get_is_live():
        log.br()
        save_deployment(network_name, artifacts)

        log.br()
        log.ok("Publishing sources...")
        LidoLendPreseeder.publish_source(instance)
