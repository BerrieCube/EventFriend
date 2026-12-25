class DataOwner {
  Future<void> Function()? onYield;
  Future<void> Function()? onSyncRequest;
  bool get isOwner => true;
  Future<void> takeOver() async {}
  Future<bool> tryAcquire({Duration syncTimeout = Duration.zero}) async => true;
  void release() {}
}

final dataOwner = DataOwner();
