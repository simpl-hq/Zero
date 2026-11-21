{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE GADTs #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NamedFieldPuns #-}
{-# LANGUAGE OverloadedLists #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE StandaloneDeriving #-}
{-# LANGUAGE TypeApplications #-}
{-# OPTIONS_GHC -Wno-orphans #-}
{-# OPTIONS_GHC -fno-warn-ambiguous-fields #-}

module OperatorTests (operatorTests) where

import Data.Bifunctor (second)
import qualified Data.List.NonEmpty as L
import Zero.Chat
import Zero.Chat.Controller (ChatConfig (..), PresetServers (..))
import Zero.Chat.Operators
import Zero.Chat.Operators.Presets
import Zero.Chat.Protocol (RelayProfile (..), mkRelayProfile)
import Zero.Chat.Types
import Zero.FileTransfer.Client.Presets (defaultXFTPServers)
import Zero.Messaging.Agent.Env.SQLite (ServerCfg (..), ServerRoles (..), allRoles)
import Zero.Messaging.Agent.Store.Entity
import Zero.Messaging.Encoding.String
import Zero.Messaging.Protocol
import Test.Hspec

operatorTests :: Spec
operatorTests = describe "managing server operators" $ do
  validateServersTest
  updatedServersTest
  perServerRolesTest

validateServersTest :: Spec
validateServersTest = describe "validate user servers" $ do
  it "should pass valid user servers" $ validateUserServers [valid] [] `shouldBe` ([], [])
  it "should fail without servers" $ do
    validateUserServers [invalidNoServers] [] `shouldBe` ([USENoServers aSMP Nothing], [USWNoNamesServers Nothing])
    validateUserServers [invalidDisabled] [] `shouldBe` ([USENoServers aSMP Nothing], [USWNoNamesServers Nothing])
    validateUserServers [invalidDisabledOp] [] `shouldBe` ([USENoServers aSMP Nothing, USENoServers aXFTP Nothing], [USWNoChatRelays Nothing, USWNoNamesServers Nothing])
  it "should fail without servers with storage role" $ do
    validateUserServers [invalidNoStorage] [] `shouldBe` ([USEStorageMissing aSMP Nothing], [])
  it "should fail with duplicate host" $ do
    validateUserServers [invalidDuplicateSrv] []
      `shouldBe` ( [ USEDuplicateServer aSMP "smp://pJ5gVPxIPmCXflOJ7W7avwpDka1mEHcNaHEqcAwBx0c=@zerorelay.simpl.global" "zerorelay.simpl.global",
                     USEDuplicateServer aSMP "smp://abcd@zerorelay.simpl.global" "zerorelay.simpl.global"
                   ],
                   []
                 )
  it "should warn without chat relays" $
    validateUserServers [invalidNoChatRelays] [] `shouldBe` ([], [USWNoChatRelays Nothing])
  it "should allow duplicate chat relay name" $
    validateUserServers [duplicateChatRelayName] [] `shouldBe` ([], [])
  it "should fail with duplicate chat relay address" $ do
    validateUserServers [invalidDuplicateChatRelayAddress] []
      `shouldBe` ( [ USEDuplicateChatRelayAddress "Zero Relay 2" duplicateAddr,
                     USEDuplicateChatRelayAddress "chat_relay_4" duplicateAddr
                   ],
                   []
                 )
  where
    aSMP = AProtocolType SPSMP
    aXFTP = AProtocolType SPXFTP

updatedServersTest :: Spec
updatedServersTest = describe "validate user servers" $ do
  it "adding preset operators on first start" $ do
    let ops' :: [(Maybe PresetOperator, Maybe AServerOperator)] =
          updatedServerOperators operators []
    length ops' `shouldBe` 2
    all addedPreset ops' `shouldBe` True
    let ops'' :: [(Maybe PresetOperator, Maybe ServerOperator)] =
          saveOps ops'
    uss <- groupByOperator' (ops'', [], [], [])
    length uss `shouldBe` 3
    [op1, op2, op3] <- pure $ map updatedUserServers uss
    [p1, p2] <- pure operators
    sameServers p1 op1
    sameRelays p1 op1
    sameServers p2 op2
    sameRelays p2 op2
    null (servers' SPSMP op3) `shouldBe` True
    null (servers' SPXFTP op3) `shouldBe` True
    null (chatRelays' op3) `shouldBe` True
  it "adding preset operators and assigning servers to operator for existing users" $ do
    let ops' = updatedServerOperators operators []
        ops'' = saveOps ops'
    uss <-
      groupByOperator'
        ( ops'',
          saveSrvs $ zeroChatSMPServers <> [newUserServer "smp://abcd@smp.example.im"],
          saveSrvs $ map (presetServer True) $ L.take 3 defaultXFTPServers,
          saveRelays $ zeroChatRelays <> [newChatRelay (mkRelayProfile "custom_relay" Nothing) ["example.im"] customRelayAddr]
        )
    [op1, op2, op3] <- pure $ map updatedUserServers uss
    [p1, p2] <- pure operators
    sameServers p1 op1
    sameRelays p1 op1
    sameServers p2 op2
    sameRelays p2 op2
    map srvHost' (servers' SPSMP op3) `shouldBe` [["smp.example.im"]]
    null (servers' SPXFTP op3) `shouldBe` True
    map relayName' (chatRelays' op3) `shouldBe` ["custom_relay"]
  where
    addedPreset = \case
      (Just PresetOperator {operator = Just op}, Just (ASO SDBNew op')) -> operatorTag op == operatorTag op'
      _ -> False
    saveOps = zipWith (\i -> second ((\(ASO _ op) -> op {operatorId = DBEntityId i}) <$>)) [1 ..]
    saveSrvs = zipWith (\i srv -> srv {serverId = DBEntityId i}) [1 ..]
    saveRelays = zipWith (\i relay -> relay {chatRelayId = DBEntityId i}) [1 ..]
    sameServers preset op = do
      map srvHost (pServers SPSMP preset) `shouldBe` map srvHost' (servers' SPSMP op)
      map srvHost (pServers SPXFTP preset) `shouldBe` map srvHost' (servers' SPXFTP op)
    sameRelays PresetOperator {chatRelays = presetRelays} op =
      map chatRelayAddress presetRelays `shouldBe` map relayAddr' (chatRelays' op)
    srvHost' (AUS _ s) = srvHost s
    relayAddr' (AUCR _ r) = chatRelayAddress r
    relayName' (AUCR _ UserChatRelay {relayProfile = RelayProfile {displayName}}) = displayName
    PresetServers {operators} = presetServers defaultChatConfig
    customRelayAddr = either error id $ strDecode "https://relay.example.im/r#Pz9qz7ZVljMofoRxiDDpL_w2DZSazK8IgafxqnWKv6Y"

perServerRolesTest :: Spec
perServerRolesTest = describe "per-server roles" $ do
  describe "agentServerCfgs resolution" $ do
    it "self-hosted server keeps its per-server roles" $
      case agentServerCfgs SPSMP opDomains [selfHostedSMP (ServerRolesOverride (Just True) (Just False) (Just True))] of
        [ServerCfg {operator, roles}] -> do
          operator `shouldBe` Nothing
          rolesTuple roles `shouldBe` (True, False, True)
        cfgs -> expectationFailure $ "expected one self-hosted ServerCfg, got: " <> show cfgs
    it "self-hosted server without roles falls back to default roles" $
      case agentServerCfgs SPSMP opDomains [selfHostedSMP emptyServerRolesOverride] of
        [ServerCfg {operator, roles}] -> do
          operator `shouldBe` Nothing
          rolesTuple roles `shouldBe` (True, True, False)
        cfgs -> expectationFailure $ "expected one self-hosted ServerCfg, got: " <> show cfgs
    it "self-hosted partial override keeps defaults for unset roles" $
      case agentServerCfgs SPSMP opDomains [selfHostedSMP (ServerRolesOverride Nothing Nothing (Just True))] of
        [ServerCfg {operator, roles}] -> do
          operator `shouldBe` Nothing
          rolesTuple roles `shouldBe` (True, True, True)
        cfgs -> expectationFailure $ "expected one self-hosted ServerCfg, got: " <> show cfgs
    it "self-hosted explicit No overrides a default-yes role" $
      case agentServerCfgs SPSMP opDomains [selfHostedSMP (ServerRolesOverride (Just False) Nothing Nothing)] of
        [ServerCfg {operator, roles}] -> do
          operator `shouldBe` Nothing
          rolesTuple roles `shouldBe` (False, True, False)
        cfgs -> expectationFailure $ "expected one self-hosted ServerCfg, got: " <> show cfgs
    it "operator-matched server without override inherits operator roles" $
      case agentServerCfgs SPSMP opDomains [opMatchedSMP emptyServerRolesOverride] of
        [ServerCfg {operator, roles}] -> do
          operator `shouldBe` Just 1
          rolesTuple roles `shouldBe` (True, True, True)
        cfgs -> expectationFailure $ "expected one operator-matched ServerCfg, got: " <> show cfgs
    it "operator-matched server applies its override over operator roles" $
      case agentServerCfgs SPSMP opDomains [opMatchedSMP (ServerRolesOverride (Just False) Nothing (Just False))] of
        [ServerCfg {operator, roles}] -> do
          operator `shouldBe` Just 1
          rolesTuple roles `shouldBe` (False, True, False)
        cfgs -> expectationFailure $ "expected one operator-matched ServerCfg, got: " <> show cfgs
    it "two self-hosted servers resolve their three roles independently" $
      let a = (newUserServer "smp://abcd@self.example.com" :: NewUserServer 'PSMP) {roles = ServerRolesOverride (Just False) (Just True) (Just True)}
          b = (newUserServer "smp://abcd@self2.example.com" :: NewUserServer 'PSMP) {roles = ServerRolesOverride (Just True) (Just False) Nothing}
       in case agentServerCfgs SPSMP opDomains [a, b] of
            [ServerCfg {operator = opA, roles = rolesA}, ServerCfg {operator = opB, roles = rolesB}] -> do
              (opA, opB) `shouldBe` (Nothing, Nothing)
              rolesTuple rolesA `shouldBe` (False, True, True)
              rolesTuple rolesB `shouldBe` (True, False, False)
            cfgs -> expectationFailure $ "expected two self-hosted ServerCfgs, got: " <> show cfgs
  describe "validateUserServers per-server names coverage" $ do
    it "self-hosted-only user without names servers warns USWNoNamesServers" $ do
      let (_errs, warns) = validateUserServers [selfHostedUser emptyServerRolesOverride] []
      warns `shouldSatisfy` elem (USWNoNamesServers Nothing)
    it "self-hosted user with a names server does not warn USWNoNamesServers" $ do
      let (_errs, warns) = validateUserServers [selfHostedUser (ServerRolesOverride Nothing Nothing (Just True))] []
      warns `shouldSatisfy` notElem (USWNoNamesServers Nothing)
  where
    testOp = operatorZero {operatorId = DBEntityId 1}
    opDomains = operatorDomains [testOp]
    selfHostedSMP :: ServerRolesOverride -> NewUserServer 'PSMP
    selfHostedSMP r = (newUserServer "smp://abcd@self.example.com" :: NewUserServer 'PSMP) {roles = r}
    opMatchedSMP :: ServerRolesOverride -> NewUserServer 'PSMP
    opMatchedSMP r = (newUserServer "smp://abcd@zerorelay.simpl.global" :: NewUserServer 'PSMP) {roles = r}
    selfHostedUser :: ServerRolesOverride -> UpdatedUserOperatorServers
    selfHostedUser r =
      UpdatedUserOperatorServers
        { operator = Nothing,
          smpServers = [AUS SDBNew $ selfHostedSMP r],
          xftpServers = [],
          chatRelays = []
        }
    rolesTuple :: ServerRoles -> (Bool, Bool, Bool)
    rolesTuple ServerRoles {storage, proxy, names} = (storage, proxy, names)

deriving instance Eq User

deriving instance Eq UserServersError

deriving instance Eq UserServersWarning

testChatRelays :: [NewUserChatRelay]
testChatRelays =
  [ presetChatRelay True (mkRelayProfile "Zero Relay 1" Nothing) ["zerorelay.simpl.global"] (either error id $ strDecode "https://zerorelay.simpl.global/r#Fp5RWXkiRFg-hgcDwC2v-MWnPfvEf42RgCqREntW0mw"),
    presetChatRelay True (mkRelayProfile "Zero Relay 2" Nothing) ["zerorelay.simpl.global"] duplicateAddr
  ]

valid :: UpdatedUserOperatorServers
valid =
  UpdatedUserOperatorServers
    { operator = Just operatorZero {operatorId = DBEntityId 1},
      smpServers = map (AUS SDBNew) zeroChatSMPServers,
      xftpServers = map (AUS SDBNew . presetServer True) $ L.toList defaultXFTPServers,
      chatRelays = map (AUCR SDBNew) testChatRelays
    }

invalidNoServers :: UpdatedUserOperatorServers
invalidNoServers = (valid :: UpdatedUserOperatorServers) {smpServers = []}

invalidDisabled :: UpdatedUserOperatorServers
invalidDisabled =
  (valid :: UpdatedUserOperatorServers)
    { smpServers = map (AUS SDBNew . (\srv -> (srv :: NewUserServer 'PSMP) {enabled = False})) zeroChatSMPServers
    }

invalidDisabledOp :: UpdatedUserOperatorServers
invalidDisabledOp =
  (valid :: UpdatedUserOperatorServers)
    { operator = Just operatorZero {operatorId = DBEntityId 1, enabled = False}
    }

invalidNoStorage :: UpdatedUserOperatorServers
invalidNoStorage =
  (valid :: UpdatedUserOperatorServers)
    { operator = Just operatorZero {operatorId = DBEntityId 1, smpRoles = allRoles {storage = False}}
    }

invalidDuplicateSrv :: UpdatedUserOperatorServers
invalidDuplicateSrv =
  (valid :: UpdatedUserOperatorServers)
    { smpServers = map (AUS SDBNew) $ zeroChatSMPServers <> [presetServer True "smp://abcd@zerorelay.simpl.global:5223"]
    }

invalidNoChatRelays :: UpdatedUserOperatorServers
invalidNoChatRelays = (valid :: UpdatedUserOperatorServers) {chatRelays = []}

duplicateChatRelayName :: UpdatedUserOperatorServers
duplicateChatRelayName =
  (valid :: UpdatedUserOperatorServers)
    { chatRelays = map (AUCR SDBNew) $ testChatRelays <> [presetChatRelay True (mkRelayProfile "Zero Relay 1" Nothing) ["zerorelay.simpl.global"] (either error id $ strDecode "https://zerocdn.simpl.global/r#Pz9qz7ZVljMofoRxiDDpL_w2DZSazK8IgafxqnWKv6Y")]
    }

invalidDuplicateChatRelayAddress :: UpdatedUserOperatorServers
invalidDuplicateChatRelayAddress =
  (valid :: UpdatedUserOperatorServers)
    { chatRelays = map (AUCR SDBNew) $ testChatRelays <> [presetChatRelay True (mkRelayProfile "chat_relay_4" Nothing) ["zerorelay.simpl.global"] duplicateAddr]
    }

duplicateAddr :: ShortLinkContact
duplicateAddr = either error id $ strDecode "https://zeroeu.simpl.global/r#_qlQfogHGDJ8MAF2wKmkglRBM-xHR142gDJstKiGRQQ"
