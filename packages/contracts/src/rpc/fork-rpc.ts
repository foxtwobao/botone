import { oc } from "@orpc/contract";
import { z } from "zod";
import {
  MarketplaceBotAdminCreateInput,
  MarketplaceBotAdminListInput,
  MarketplaceBotAdminRowSchema,
  MarketplaceBotAdminSetStatusInput,
  MarketplaceBotAdminUpdateInput,
  MarketplaceBotCatalogInput,
  MarketplaceBotCatalogSchema,
  MarketplaceBotFromBotInput,
  MarketplaceBotFromBotSchema,
  MarketplaceBotGetInput,
  MarketplaceBotInstallInput,
  MarketplaceBotInstallOutput,
  MarketplaceBotListingSchema,
  MarketplaceBotSourceSchema,
} from "../bot-marketplace.js";
import { hostExecutionContract } from "../host-executions.js";

export const forkRpc = {
  executions: { host: hostExecutionContract },
  botMarketplace: {
    catalog: oc.input(MarketplaceBotCatalogInput).output(MarketplaceBotCatalogSchema),
    get: oc.input(MarketplaceBotGetInput).output(MarketplaceBotListingSchema),
    install: oc.input(MarketplaceBotInstallInput).output(MarketplaceBotInstallOutput),
    /** Admins only: the ops console maintains the catalog here. */
    admin: {
      list: oc.input(MarketplaceBotAdminListInput).output(z.array(MarketplaceBotAdminRowSchema)),
      create: oc.input(MarketplaceBotAdminCreateInput).output(MarketplaceBotAdminRowSchema),
      update: oc.input(MarketplaceBotAdminUpdateInput).output(MarketplaceBotAdminRowSchema),
      setStatus: oc.input(MarketplaceBotAdminSetStatusInput).output(MarketplaceBotAdminRowSchema),
      /** The bots in the admin's Space a listing can be built from. */
      sources: oc.input(z.strictObject({})).output(z.array(MarketplaceBotSourceSchema)),
      /** What a listing copies from one of those bots. */
      fromBot: oc.input(MarketplaceBotFromBotInput).output(MarketplaceBotFromBotSchema),
    },
  },
};
