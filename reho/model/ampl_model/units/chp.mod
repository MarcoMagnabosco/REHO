######################################################################################################################
#--------------------------------------------------------------------------------------------------------------------#
# Building-level cogeneration (CHP) on CH4 (new CH4 layer, NaturalGas is not used)
#--------------------------------------------------------------------------------------------------------------------#
######################################################################################################################
# One model for three technologies (rows in building_units.csv, UnitOfType = CHP):
#   CHP_ICE    : retrofitted internal combustion engine - cheap, low electrical efficiency
#   CHP_ICE_CC : same engine with CO2 capture            - electrical efficiency reduced by P5
#   CHP_rSOC   : solid oxide cell in fuel-cell mode      - expensive, high electrical efficiency
# Built from ng_cogeneration_district.mod (energy balances) and ng_boiler.mod (heat delivered to the building).
# Later: biogas as second fuel (efficiency = sum per fuel), see commented constraint below.
# Size (Units_Mult) is in kW electric (ref_unit = kWe).
# Unit names in the model end with the building, e.g. CHP_ICE_Building1, so match() finds the technology.

# electrical and thermal efficiency, on the CH4 input (LHV)
# rSOC: electrical 0.643 = SOFC_elec_eff_CH4 of REHO rsoc.mod (Aspen/OSMOSE modelling, A. Waeber / X. Wei / S. Sharma)
#       (rsoc.mod gives a usable heat of 0.2972 + 0.0413 = 0.338, here the rule of Arthur below is used: 0.286)
# ICE : electrical 0.25 (Arthur)
# thermal efficiency of ICE and rSOC: (1 - eta_el) x 0.8 (Arthur, P4)
# ICE_CC : same engine as ICE, minus the energy used by the CO2 capture (P5, two penalties below)

# P5 - energy used by the post-combustion CO2 capture (amine solvent), per kWh of CH4 burnt
# captured CO2 per kWh CH4 = 0.9 x 4.53 mol x 0.044 kg/mol = 0.179 kg (see CHP_CO2 at the end of this file)
# electricity: fans 15.3 kWh/t CO2 (Hagg 2017, Corre SIdata "Post-combustion CC")
#            + compression of the CO2 ~100-120 kWh/t CO2 (Jackson & Brodal 2018, E&ES 167 012031)
#            -> 120 kWh/t = 0.120 kWh/kg x 0.179 kg = 0.0215 kWh el per kWh CH4
# heat: regeneration of the solvent (reboiler) 3.7 GJ/t CO2 (MEA, 3.6-4 GJ/t: Masoudi et al. 2017, IJGGC 63 321)
#       -> 3.7 GJ/t = 1.028 kWh/kg x 0.179 kg = 0.184 kWh heat per kWh CH4, taken from the engine heat
param CHP_CC_el_penalty{u in UnitsOfType['CHP']} default 0.0215;
param CHP_CC_heat_penalty{u in UnitsOfType['CHP']} default 0.184;

param CHP_E_efficiency_ch4{u in UnitsOfType['CHP']} default (if match(u, 'rSOC') > 0 then 0.643 else if match(u, 'ICE_CC') > 0 then 0.25 - CHP_CC_el_penalty[u] else 0.25);
# ICE_CC: heat of the ICE (1 - 0.25) x 0.8 = 0.60 minus the reboiler heat -> 0.416 (not (1 - eta_el) x 0.8, which would give MORE heat with capture)
param CHP_Q_efficiency_ch4{u in UnitsOfType['CHP']} default (if match(u, 'ICE_CC') > 0 then (1 - 0.25) * 0.8 - CHP_CC_heat_penalty[u] else (1 - CHP_E_efficiency_ch4[u]) * 0.8);  # P4 = (1 - P3) x 0.8 (Arthur)
param CHP_partload_max{u in UnitsOfType['CHP']} default 1; # 100% max size

# subject to CHP_electricity{h in House, u in UnitsOfType['CHP'] inter UnitsOfHouse[h], p in Period, t in Time[p]}:
# Units_supply['Electricity',u,p,t] <= CHP_E_efficiency_ch4[u]    * Units_demand['CH4',u,p,t] + CHP_E_efficiency_biogas[u] * Units_demand['Biogas',u,p,t];

# ELECTRICITY produced = eta_el x CH4 consumed
# "=" and not "<=": with "<=" the CHP could burn CH4 for heat only with size 0 (free boiler, seen in the CHP_ICE_CC run)
subject to CHP_electricity{h in House, u in UnitsOfType['CHP'] inter UnitsOfHouse[h], p in Period, t in Time[p]}:
Units_supply['Electricity',u,p,t] = CHP_E_efficiency_ch4[u]*Units_demand['CH4',u,p,t];

# HEAT delivered to the building (space heating and hot water) = eta_th x CH4 consumed, as in ng_boiler.mod
subject to CHP_heat{h in House, u in UnitsOfType['CHP'] inter UnitsOfHouse[h], p in Period, t in Time[p]}:
sum{st in StreamsOfUnit[u], se in ServicesOfStream[st]} Streams_Q[se,st,p,t] = CHP_Q_efficiency_ch4[u]*Units_demand['CH4',u,p,t];

# SIZE: the electrical output cannot exceed the installed size (kWe)
subject to CHP_size{h in House, u in UnitsOfType['CHP'] inter UnitsOfHouse[h], p in Period, t in Time[p]}:
Units_supply['Electricity',u,p,t] <= Units_Mult[u]*CHP_partload_max[u];

# No minimum part load (unlike the district unit, 50%): the building CHP can also stay off.

# CO2 CAPTURED by CHP_ICE_CC and CHP_rSOC -> CO2 layer [mol], exported to OSMOSE (sequestration / methanation, Arthur 03/12 and 10/12)
# 1 kWh CH4 = 1/(0.016 kg/mol x 49.7/3.6 kWh/kg) = 4.53 mol CH4 -> 4.53 mol CO2 when burnt (same conversion as rsoc.mod)
# ICE_CC: capture 90 % (Corre et al. 2025, section 2.3.5) -> 4.07 mol CO2 per kWh CH4
# rSOC (SOFC mode): 100 %, the CO2 leaves the anode not mixed with air (as rsoc.mod, SOFC_energy_balance_2) -> 4.53 mol CO2 per kWh CH4, no capture penalty
# "=" and not "<=": all the captured CO2 leaves the building, REHO does not choose it
# CHP_ICE (no capture) has no CO2 layer; ICE_CC and rSOC need the CO2 grid to exist (building_units.csv)
param CHP_CO2_capture{u in UnitsOfType['CHP']} default (if match(u, 'ICE_CC') > 0 then 0.9 else if match(u, 'rSOC') > 0 then 1 else 0);
param CHP_mol_CO2_per_kWh_CH4{u in UnitsOfType['CHP']} default 1/(0.016*49.7/3.6);

subject to CHP_CO2{h in House, u in UnitsOfType['CHP'] inter UnitsOfHouse[h], p in Period, t in Time[p] : CHP_CO2_capture[u] > 0}:
Units_supply['CO2',u,p,t] = CHP_CO2_capture[u]*CHP_mol_CO2_per_kWh_CH4[u]*Units_demand['CH4',u,p,t];
