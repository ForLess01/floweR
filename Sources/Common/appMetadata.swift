public let stableFlowerAppId: String = "dev.rendo.flower"
#if DEBUG
    public let flowerAppId: String = "dev.rendo.flower.debug"
    public let flowerAppName: String = "floweR-Debug"
#else
    public let flowerAppId: String = stableFlowerAppId
    public let flowerAppName: String = "floweR"
#endif
