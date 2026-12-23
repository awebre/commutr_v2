//
//  MathUtils.swift
//  commutr_v2
//
//  Created by Austin Webre on 11/21/23.
//

import Foundation

enum MathUtils {
    static let kilometersPerMile: Decimal = 1.609344
    static let litersPerGallon: Decimal = 3.785411784

    static func fuelEconomy(fuelAmount: Decimal?, distance: Decimal?) -> Decimal {
        guard let fuel = fuelAmount, let d = distance,
              !fuel.isNaN, !d.isNaN, fuel > 0, d >= 0 else {
            return 0
        }
        return self.round(decimal: d / fuel, scale: 2, mode: .bankers)
    }

    static func totalCost(fuelAmount: Decimal?, pricePerFuelAmount: Decimal?) -> Decimal {
        guard let fuel = fuelAmount, let price = pricePerFuelAmount,
              !fuel.isNaN, !price.isNaN else {
            return 0
        }
        return self.round(decimal: fuel * price, scale: 2, mode: .bankers)
    }

    static func round(decimal: Decimal, scale: Int, mode: NSDecimalNumber.RoundingMode) -> Decimal {
        var copy = decimal
        var rounded = Decimal()
        NSDecimalRound(&rounded, &copy, scale, mode)
        return rounded
    }
}
