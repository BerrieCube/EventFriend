class DataOwner {
  Future<void> Function()? onYield;
  Future<void> Function()? onSyncRequest;
  Future<void> Function(String cmd)? onAction;
  bool get isOwner => true;
  Future<void> takeOver() async {}
  Future<bool> tryAcquire(
          {String ask = 'sync', Duration syncTimeout = Duration.zero}) async => true;
  void release() {}
}

final dataOwner = DataOwner();
