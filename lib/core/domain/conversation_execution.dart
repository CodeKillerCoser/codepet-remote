part of 'models.dart';

class ConversationSummary {
  const ConversationSummary({
    required this.id,
    required this.providerId,
    required this.title,
    required this.status,
    required this.permissionLevel,
    required this.createdAt,
    required this.updatedAt,
    this.preview,
    this.model,
    this.reasoningEffort,
    this.workspaceRoot,
    this.project,
    this.activeTurn,
    this.turnSendSelection,
    this.resource,
    this.readState = const ConversationReadState(
      unread: false,
      activityVersion: 'activity-0',
    ),
  });

  final String id;
  final String providerId;
  final String title;
  final String? preview;
  final ConversationStatus status;

  /// Provider-defined permission mode. Gateway v1 intentionally leaves this
  /// value open so each Provider can expose its native permission policy.
  final String permissionLevel;
  final String? model;
  final String? reasoningEffort;
  final String? workspaceRoot;

  /// Project ownership is independent from [workspaceRoot], which is only the
  /// conversation's current working directory.
  final RoutedResourceId? project;
  final DateTime createdAt;
  final DateTime updatedAt;
  final TurnTask? activeTurn;
  final TurnSendSelection? turnSendSelection;
  final RoutedResourceId? resource;
  final ConversationReadState readState;

  /// Runtime metadata can lack project ownership even when a list established
  /// it (for example a resumed native thread with a legacy project assignment).
  /// Only that field uses a fallback; status, title and execution settings keep
  /// the incoming values. Authoritative list replacement does not use this merge.
  ConversationSummary mergeRuntimeMetadata(ConversationSummary incoming) {
    if (id != incoming.id ||
        providerId != incoming.providerId ||
        (resource != null &&
            incoming.resource != null &&
            resource != incoming.resource) ||
        incoming.project != null ||
        project == null) {
      return incoming;
    }
    return ConversationSummary(
      id: incoming.id,
      providerId: incoming.providerId,
      title: incoming.title,
      status: incoming.status,
      permissionLevel: incoming.permissionLevel,
      createdAt: incoming.createdAt,
      updatedAt: incoming.updatedAt,
      preview: incoming.preview,
      model: incoming.model,
      reasoningEffort: incoming.reasoningEffort,
      workspaceRoot: incoming.workspaceRoot,
      project: project,
      activeTurn: incoming.activeTurn,
      turnSendSelection: incoming.turnSendSelection,
      resource: incoming.resource,
      readState: incoming.readState,
    );
  }

  ConversationSummary withReadState(ConversationReadState value) =>
      ConversationSummary(
        id: id,
        providerId: providerId,
        title: title,
        status: status,
        permissionLevel: permissionLevel,
        createdAt: createdAt,
        updatedAt: updatedAt,
        preview: preview,
        model: model,
        reasoningEffort: reasoningEffort,
        workspaceRoot: workspaceRoot,
        project: project,
        activeTurn: activeTurn,
        turnSendSelection: turnSendSelection,
        resource: resource,
        readState: value,
      );

  ConversationSummary withTurn(TurnTask turn) => ConversationSummary(
    id: id,
    providerId: providerId,
    title: title,
    status: switch (turn.status) {
      TurnStatus.unknown => ConversationStatus.unknown,
      TurnStatus.queued || TurnStatus.running => ConversationStatus.running,
      TurnStatus.waitingApproval => ConversationStatus.waitingApproval,
      TurnStatus.failed => ConversationStatus.error,
      TurnStatus.completed || TurnStatus.interrupted => ConversationStatus.idle,
    },
    permissionLevel: permissionLevel,
    createdAt: createdAt,
    updatedAt: updatedAt.isAfter(turn.updatedAt) ? updatedAt : turn.updatedAt,
    preview: preview,
    model: model,
    reasoningEffort: reasoningEffort,
    workspaceRoot: workspaceRoot,
    project: project,
    activeTurn: turn.status.isTerminal ? null : turn,
    turnSendSelection: turnSendSelection,
    resource: resource,
    readState: readState,
  );
}

/// Current execution is keyed by the Host summary's active turn. Historical
/// turns can complete a matching turn, but cannot nominate a steering target.
class ConversationExecution {
  const ConversationExecution(this.status, this.activeTurn);

  final ConversationStatus status;
  final TurnTask? activeTurn;

  bool get acceptsInput =>
      status != ConversationStatus.unknown && status != ConversationStatus.archived;

  bool get blocksSend =>
      status != ConversationStatus.idle && status != ConversationStatus.error;

  TurnTask? get steerTarget =>
      status == ConversationStatus.running && activeTurn?.resource != null
      ? activeTurn
      : null;

  factory ConversationExecution.fromSummary(
    ConversationSummary summary,
    List<GatewayMessage> messages,
  ) {
    final status = summary.status;
    final turn = summary.activeTurn;
    if (status == ConversationStatus.archived ||
        status == ConversationStatus.unknown ||
        status == ConversationStatus.error ||
        turn == null) {
      return ConversationExecution(status, null);
    }
    if (turn.status.isTerminal) {
      return ConversationExecution(
        status == ConversationStatus.running
            ? summary.withTurn(turn).status
            : status,
        null,
      );
    }
    if (status == ConversationStatus.waitingApproval ||
        status == ConversationStatus.waitingUserInput) {
      return ConversationExecution(status, turn);
    }
    if (turn.status == TurnStatus.waitingApproval ||
        messages.any(
          (message) =>
              message.turnId == turn.id &&
              message.kind == 'approval' &&
              message.approvalStatus == 'pending',
        )) {
      return ConversationExecution(ConversationStatus.waitingApproval, turn);
    }
    return ConversationExecution(
      turn.status == TurnStatus.unknown
          ? ConversationStatus.unknown
          : ConversationStatus.running,
      turn,
    );
  }
}
