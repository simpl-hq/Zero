{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DuplicateRecordFields #-}
{-# LANGUAGE OverloadedLists #-}
{-# LANGUAGE OverloadedStrings #-}

module Zero.Chat.Operators.Presets where

import Data.List.NonEmpty (NonEmpty)
import qualified Data.List.NonEmpty as L
import Zero.Chat.Operators
import Zero.Messaging.Agent.Env.SQLite (ServerRoles (..), allRoles)
import Zero.Messaging.Agent.Store.Entity
import Zero.Messaging.Protocol (ProtocolType (..), SMPServer)

operatorZero :: NewServerOperator
operatorZero =
  ServerOperator
    { operatorId = DBNewEntity,
      operatorTag = Just OTZero,
      tradeName = "Zero NA",
      legalName = Just "Simpl",
      serverDomains = ["zerorelay.simpl.global", "zerocdn.simpl.global"],
      conditionsAcceptance = CARequired Nothing,
      enabled = True,
      smpRoles = allRoles,
      xftpRoles = allRoles
    }

operatorFlux :: NewServerOperator
operatorFlux =
  ServerOperator
    { operatorId = DBNewEntity,
      operatorTag = Just OTFlux,
      tradeName = "Zero EU",
      legalName = Just "Simpl",
      serverDomains = ["zeroeu.simpl.global"],
      conditionsAcceptance = CARequired Nothing,
      enabled = True,
      smpRoles = allRoles,
      xftpRoles = ServerRoles {storage = False, proxy = False, names = False}
    }

allPresetServers :: NonEmpty SMPServer
allPresetServers = enabledZeroSMPServers <> fluxSMPServers_

zeroChatSMPServers :: [NewUserServer 'PSMP]
zeroChatSMPServers = map (presetServer' True) (L.toList enabledZeroSMPServers)

enabledZeroSMPServers :: NonEmpty SMPServer
enabledZeroSMPServers =
  [ "smp://pJ5gVPxIPmCXflOJ7W7avwpDka1mEHcNaHEqcAwBx0c=@zerorelay.simpl.global:5223"
  ]

zeroChatRelays :: [NewUserChatRelay]
zeroChatRelays = []

fluxSMPServers :: [NewUserServer 'PSMP]
fluxSMPServers = map (presetServer' True) (L.toList fluxSMPServers_)

fluxSMPServers_ :: NonEmpty SMPServer
fluxSMPServers_ =
  [ "smp://TctoW4I8Pkb7i547zF_zX4OEj0EG1GEFYfh1QAPD3Ok=@zeroeu.simpl.global:5223"
  ]

fluxXFTPServers :: [NewUserServer 'PXFTP]
fluxXFTPServers = []
