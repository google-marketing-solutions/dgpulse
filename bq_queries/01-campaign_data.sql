-- Copyright 2025 Google LLC
--
-- Licensed under the Apache License, Version 2.0 (the "License");
-- you may not use this file except in compliance with the License.
-- You may obtain a copy of the License at
--
--     https://www.apache.org/licenses/LICENSE-2.0
--
-- Unless required by applicable law or agreed to in writing, software
-- distributed under the License is distributed on an "AS IS" BASIS,
-- WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
-- See the License for the specific language governing permissions and
-- limitations under the License.
/*
 This script will create a dataset for the post processing queries and it will organize
 data from campaigns and link external account ids to ocid (OperatingCustomerId)
 to generate the deep link URLs.

 @param {bq_dataset} to be replaced by the answers.json's respective value (e.g.:dgpulse).
 */

CREATE
OR REPLACE TABLE `{bq_dataset}_bq.campaign_data` AS
WITH targets_raw AS (
  SELECT
    account_id,
    campaign_id,
    CASE
      WHEN campaign_mcv_troas > 0 THEN campaign_mcv_troas
      WHEN campaign_troas > 0 THEN campaign_troas
      WHEN bidding_strategy_mcv_troas > 0 THEN bidding_strategy_mcv_troas
      WHEN bidding_strategy_troas > 0 THEN bidding_strategy_troas
      ELSE 0
    END AS troas,
    CASE
      WHEN campaign_mc_tcpa > 0 THEN campaign_mc_tcpa
      WHEN campaign_tcpa > 0 THEN campaign_tcpa
      WHEN bidding_strategy_mc_tcpa > 0 THEN bidding_strategy_mc_tcpa
      WHEN bidding_strategy_tcpa > 0 THEN bidding_strategy_tcpa
      ELSE 0
    END AS tcpa
  FROM
    `{bq_dataset}.campaign_settings`
),
campaigns_with_lookalikes AS (
  SELECT
    DISTINCT am.campaign_id
  FROM
    `{bq_dataset}.audience_metrics` AS am
  WHERE
    EXISTS (
      SELECT
        1
      FROM
        `{bq_dataset}.ad_group_criterion` AS agc
      WHERE
        am.criterion_id = agc.criterion_id
    )
),
channel_controls AS (
  SELECT
    campaign_id,
    CASE
      WHEN LOGICAL_OR(cc_config = 'SELECTED_CHANNELS') THEN 'Customised Coverage'
      WHEN LOGICAL_OR(cc_strategy = 'ALL_OWNED_AND_OPERATED_CHANNELS') THEN 'Google Channels'
      ELSE 'All Channels'
    END AS selected_channels
  FROM
    `{bq_dataset}.ad_group_ad`
  GROUP BY
    campaign_id
),
targets AS (
  SELECT
    account_id,
    campaign_id,
    ANY_VALUE(troas) AS troas,
    ANY_VALUE(tcpa) AS tcpa
  FROM
    targets_raw
  GROUP BY
    1,
    2
),
change_events AS (
  SELECT
    COUNT(*) AS change_count_by_date,
    campaign_id,
    account_id,
    FORMAT_DATETIME('%Y-%m-%d', CAST(date AS DATETIME)) AS change_date
  FROM `{bq_dataset}.change_event`
  GROUP BY
    change_date,
    campaign_id,
    account_id
)
SELECT
  C.date,
  C.account_id,
  C.account_name,
  C.campaign_id,
  C.campaign_name,
  C.bidding_strategy,
  C.shopping_disable_product_feed,
  C.shopping_merchant_id,
  SAFE_DIVIDE(C.budget_amount / 1e6, ER.rate) AS budget_amount,
  T.troas,
  SAFE_DIVIDE(T.tcpa / 1e6, ER.rate) AS tcpa,
  SAFE_DIVIDE(C.cost / 1e6, ER.rate) AS cost,
  C.conversions,
  OCID.ocid,
  CE.change_count_by_date,
  CC.selected_channels,
  IF(CWL.campaign_id IS NOT NULL, 'YES', 'NO')
    AS has_lookalike_audience,
  IF(C.bidding_strategy_system_status = 'LIMITED_BY_BUDGET', 'YES', 'NO')
    AS is_limited_by_budget
FROM
  `{bq_dataset}.campaign_settings` AS C
  LEFT JOIN targets AS T
    ON C.account_id = T.account_id
    AND C.campaign_id = T.campaign_id
  LEFT JOIN change_events AS CE
    ON C.campaign_id = CE.campaign_id
    AND C.account_id = CE.account_id
    AND C.date = CE.change_date
  LEFT JOIN `{bq_dataset}.ocid_mapping` AS OCID
    ON OCID.customer_id = C.account_id
  LEFT JOIN `{bq_dataset}.customer` AS CUST
    ON CUST.account_id = C.account_id
  LEFT JOIN `{bq_dataset}_reference_data.exchange_rates` AS ER
    ON UPPER(CUST.currency_code) = UPPER(ER.target_currency)
    AND UPPER(ER.base_currency) = 'USD'
  LEFT JOIN campaigns_with_lookalikes AS CWL
    ON C.campaign_id = CWL.campaign_id
  LEFT JOIN channel_controls AS CC
    ON C.campaign_id = CC.campaign_id;
