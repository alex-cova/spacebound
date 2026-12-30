@_exported import BuildSupport
@_exported import SpringSupport
@_exported import SwiftInterop

import ClassFile
import Foundation

extension LazyClassCatalog: SpringCatalog {
    public func springResources(
        path: String, root: String, directory: String, suffixes: [String]
    ) throws -> [Resource] {
        try resources(path: path, root: root, directory: directory, suffixes: suffixes)
    }
}

func makeSpringClasses(_ request: BuildRequest) throws -> URL? {
    try runSpringClassMaker(inputs: request.inputs, jdkHome: request.jdkHome, verbose: request.verbose)
}
