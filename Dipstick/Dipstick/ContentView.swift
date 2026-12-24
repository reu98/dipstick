import SwiftUI

struct ContentView: View {
    let controller: AppController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dipstick")
                .font(.headline)
            #if DEBUG
            ForEach(SampleReadings.allCases, id: \.self) { sample in
                Button(sample.rawValue) { controller.load(sample) }
            }
            #endif
        }
        .frame(minWidth: 280, alignment: .leading)
        .padding()
    }
}
