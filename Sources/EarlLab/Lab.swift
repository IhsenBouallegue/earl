import Foundation

enum Lab {
    /// Runs one step and prints its table; the JSON goes next to Earl's data.
    static func main(_ arguments: [String]) async -> Int32 {
        do {
            let options = try LabOptions.parse(arguments)
            let card = try await Steps.run(options)
            print("\n" + card.markdown(defaultEngine: options.step.defaultEngine))
            let url = Scorecard.outputURL(step: options.step, date: Date())
            try card.save(to: url)
            print("\nSaved \(url.path)")
            return 0
        } catch let error as LabError {
            print(error.description)
            if case .usage = error { print(LabOptions.usage) }
            return 2
        } catch {
            print("earl-lab: \(error.localizedDescription)")
            return 1
        }
    }
}
