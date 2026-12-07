import Foundation

// E-1: the bench. tools/lab.sh builds and runs this; see LabOptions.usage.
let arguments = Array(CommandLine.arguments.dropFirst())
let code = await Lab.main(arguments)
exit(code)
