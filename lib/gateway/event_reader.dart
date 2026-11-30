part of 'gateway_client.dart';

extension _AcknowledgedEventReader on ProtocolGatewayClient {
  void _receiveEvent(JsonMap raw) {
    final envelope = sdk.ProtocolEventEnvelope.fromJson(raw);
    if (!envelope.event.isKnown ||
        ProtocolGatewayClient._mapper.isUnsupportedEvent(envelope)) {
      if (_seenEventCursors.add(envelope.eventCursor)) {
        _latestEventCursor = envelope.eventCursor;
        _windowEvents.add(
          UnknownGatewayEvent(
            eventCursor: envelope.eventCursor,
            name: envelope.event.toJson(),
            payload: const {},
          ),
        );
      }
      return;
    }
    final event = ProtocolGatewayClient._mapper.event(
      envelope,
      expectedDeviceId: expectedDeviceId,
      expectedProviderRouteKeys: _providerIds,
    );
    if (!_seenEventCursors.add(event.eventCursor)) {
      _duplicateEventCount++;
      if (_duplicateEventCount == 1 || _duplicateEventCount % 50 == 0) {
        _log.fine(
          'Duplicate Gateway events suppressed '
          'count=$_duplicateEventCount',
        );
      }
      return;
    }
    _logReceivedEvent(event);
    _latestEventCursor = event.eventCursor;
    if (event is GatewayProviderChangedEvent) {
      if (!_acceptInventoryRevision(
        event.inventoryRevision,
        event.inventoryEpoch,
      )) {
        _windowEvents.add(
          UnknownGatewayEvent(
            eventCursor: event.eventCursor,
            name: envelope.event.toJson(),
            payload: const {},
          ),
        );
        return;
      }
      _providersById[event.provider.id] = _mergeProviderSummary(event.provider);
      _providerIds = {..._providerIds, event.provider.id};
      _providerVersions.update(
        event.provider.id,
        (v) => v + 1,
        ifAbsent: () => 1,
      );
    } else if (event is GatewayProviderRemovedEvent) {
      if (!_acceptInventoryRevision(
        event.inventoryRevision,
        event.inventoryEpoch,
      )) {
        _windowEvents.add(
          UnknownGatewayEvent(
            eventCursor: event.eventCursor,
            name: envelope.event.toJson(),
            payload: const {},
          ),
        );
        return;
      }
      _providersById.remove(event.providerId);
      _providerIds = _providersById.keys.toSet();
      _providerVersions.update(
        event.providerId,
        (v) => v + 1,
        ifAbsent: () => 1,
      );
      _providerSnapshots.add(_providersById.values.toList(growable: false));
    }
    final traceContext = _traceCorrelation(envelope.traceContext);
    final shouldTraceEvent =
        event is! TurnOutputDeltaEvent || _tracedOutputTurns.add(event.turnId);
    if (shouldTraceEvent) {
      traceRecorder.instant(
        'gateway.event.received',
        context: traceContext,
        attributes: {
          'event.name': envelope.event.toJson(),
          'event.cursor': event.eventCursor,
          if (event is TurnOutputDeltaEvent) ...{
            'turn.id': event.turnId,
            'delta.bytes': event.delta.length,
            'sample': 'first-delta-per-turn',
          },
        },
      );
    }
    final observed = traceContext == null
        ? event
        : ObservedGatewayEvent(
            event: event,
            traceContext: traceContext,
            receivedAt: DateTime.now().toUtc(),
          );
    _windowEvents.add(observed);
    _events.add(observed);
  }

  Future<void> _refreshGapInventory(int generation) async {
    if (_refreshingInventory) return;
    _refreshingInventory = true;
    try {
      final page = await _call(
        () => _protocol.providerList(sdk.ProviderListRequest()),
      );
      if (generation == _readerGeneration) {
        _acceptProviderSnapshot(
          page.providers,
          page.inventoryRevision,
          page.inventoryEpoch,
        );
      }
    } catch (error) {
      _log.warning(
        'Provider inventory refresh failed; heartbeat will retry',
        error: error,
      );
    } finally {
      _refreshingInventory = false;
    }
  }

  Future<void> _readEvents(String epoch, String after, int generation) async {
    var retryMs = 250;
    String? until;
    while (generation == _readerGeneration) {
      try {
        final page = await _call(
          () => _protocol.eventRead(
            sdk.EventReadRequest(
              inventoryEpoch: epoch,
              afterCursor: after,
              untilCursor: until,
            ),
          ),
        );
        if (generation != _readerGeneration) return;
        var refresh = page.refreshRequired;
        if (!refresh) {
          final last = page.events.isEmpty
              ? after
              : (page.events.last['params'] as Map?)?['eventCursor'];
          if (last != page.throughCursor || (page.hasMore && last == after)) {
            throw const FormatException('Event page has an invalid boundary');
          }
          try {
            for (final raw in page.events) {
              _receiveEvent(Map<String, dynamic>.from(raw));
            }
          } catch (error) {
            _log.warning('Event page requires a business refresh: $error');
            refresh = true;
          }
        }
        if (refresh) {
          _latestEventCursor = page.throughCursor;
          final gap = GatewayHistoryGapEvent(eventCursor: page.throughCursor);
          _windowEvents.add(gap);
          _events.add(gap);
          unawaited(_refreshGapInventory(generation));
          _log.info(
            'Refreshing business views after event gap at ${page.throughCursor}',
          );
          // Coalesce repeated oversized updates and give fresh snapshots time to start.
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        // The next request acknowledges successful dispatch or registered recovery.
        after = page.throughCursor;
        until = !refresh && page.hasMore ? page.untilCursor : null;
        retryMs = 250;
      } catch (error, stack) {
        if (generation != _readerGeneration) return;
        if (error is GatewayProtocolException &&
            error.code == 'gateway_epoch_changed') {
          _addEventError(error, stack);
          return;
        }
        _log.warning(
          'Event read will retry from the accepted cursor',
          error: error,
        );
        await Future<void>.delayed(Duration(milliseconds: retryMs));
        retryMs = (retryMs * 2).clamp(250, 4000);
      }
    }
  }
}
