//
//  DipstickWidgetBundle.swift
//  DipstickWidget
//
//  Created by Hoàng Nguyễn on 23/12/26.
//

import WidgetKit
import SwiftUI

@main
struct DipstickWidgetBundle: WidgetBundle {
    var body: some Widget {
        DipstickWidget()
        DipstickWidgetControl()
    }
}
