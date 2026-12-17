import 'package:dashboard_contracts/dashboard_contracts.dart';

enum AdvancedVisualIssueCode {
  unknownVisualType,
  unsupportedSchemaVersion,
  invalidBudget,
  duplicateBinding,
  missingBinding,
  invalidBindingType,
  malformedBatch,
  rowBudgetExceeded,
  unsafeCustomVisual,
  offlineGeometryUnavailable,
}

final class AdvancedVisualIssue {
  const AdvancedVisualIssue(this.code, this.message);
  final AdvancedVisualIssueCode code;
  final String message;
}

final class AdvancedVisualValidation {
  AdvancedVisualValidation(List<AdvancedVisualIssue> issues)
    : issues = List<AdvancedVisualIssue>.unmodifiable(issues);
  final List<AdvancedVisualIssue> issues;
  bool get isValid => issues.isEmpty;
}

final class VisualBindingRole {
  const VisualBindingRole(this.name, this.logicalTypes, {this.required = true});
  final String name;
  final Set<String> logicalTypes;
  final bool required;
}

final class AdvancedVisualDefinition {
  AdvancedVisualDefinition({
    required this.id,
    required this.version,
    required List<VisualBindingRole> roles,
  }) : roles = List<VisualBindingRole>.unmodifiable(roles);
  final String id;
  final int version;
  final List<VisualBindingRole> roles;
}

abstract final class AdvancedVisualRegistry {
  static const _number = <String>{'integer', 'decimal', 'number'};
  static const _category = <String>{
    'text',
    'string',
    'date',
    'date-time',
    'datetime',
  };

  static final Map<String, AdvancedVisualDefinition> definitions =
      Map<String, AdvancedVisualDefinition>.unmodifiable({
        'waterfall': AdvancedVisualDefinition(
          id: 'waterfall',
          version: 1,
          roles: <VisualBindingRole>[
            VisualBindingRole('category', _category),
            VisualBindingRole('delta', _number),
          ],
        ),
        'funnel': AdvancedVisualDefinition(
          id: 'funnel',
          version: 1,
          roles: <VisualBindingRole>[
            VisualBindingRole('stage', _category),
            VisualBindingRole('value', _number),
          ],
        ),
        'scatter': AdvancedVisualDefinition(
          id: 'scatter',
          version: 1,
          roles: <VisualBindingRole>[
            VisualBindingRole('x', _number),
            VisualBindingRole('y', _number),
            VisualBindingRole('series', _category, required: false),
          ],
        ),
        'treemap': AdvancedVisualDefinition(
          id: 'treemap',
          version: 1,
          roles: <VisualBindingRole>[
            VisualBindingRole('label', _category),
            VisualBindingRole('weight', _number),
          ],
        ),
        'map': AdvancedVisualDefinition(
          id: 'map',
          version: 1,
          roles: <VisualBindingRole>[
            VisualBindingRole('latitude', _number),
            VisualBindingRole('longitude', _number),
            VisualBindingRole('region', _category, required: false),
          ],
        ),
        'decomposition_tree': AdvancedVisualDefinition(
          id: 'decomposition_tree',
          version: 1,
          roles: <VisualBindingRole>[
            VisualBindingRole('root_value', _number),
            for (var i = 1; i <= 8; i++)
              VisualBindingRole('dimension_$i', _category, required: false),
          ],
        ),
        'custom_declarative': AdvancedVisualDefinition(
          id: 'custom_declarative',
          version: 1,
          roles: const <VisualBindingRole>[],
        ),
      });

  /// Shape validation only. This does not establish query authorization or freshness.
  static AdvancedVisualValidation validateShape(
    VisualSpec spec,
    QueryBatch batch, {
    int rowBudget = 1000,
  }) {
    final issues = <AdvancedVisualIssue>[];
    if (rowBudget < 1) {
      issues.add(
        const AdvancedVisualIssue(
          AdvancedVisualIssueCode.invalidBudget,
          'Row budget must be positive.',
        ),
      );
    }
    final definition = definitions[spec.type];
    if (definition == null) {
      return AdvancedVisualValidation(<AdvancedVisualIssue>[
        const AdvancedVisualIssue(
          AdvancedVisualIssueCode.unknownVisualType,
          'Visual type is not in the D08 v1 registry.',
        ),
      ]);
    }
    if (spec.revision < 1 ||
        spec.format.schemaVersion != 1 ||
        spec.style.schemaVersion != 1 ||
        spec.interaction.schemaVersion != 1) {
      issues.add(
        const AdvancedVisualIssue(
          AdvancedVisualIssueCode.unsupportedSchemaVersion,
          'Visual, format, style and interaction versions must be supported v1.',
        ),
      );
    }
    if (batch.rows.length > rowBudget) {
      issues.add(
        AdvancedVisualIssue(
          AdvancedVisualIssueCode.rowBudgetExceeded,
          'Batch exceeds explicit row budget ' + rowBudget.toString() + '.',
        ),
      );
    }
    if (batch.rows.any((row) => row.length != batch.columns.length)) {
      issues.add(
        const AdvancedVisualIssue(
          AdvancedVisualIssueCode.malformedBatch,
          'Each row must match the declared column count.',
        ),
      );
    }

    final columnsById = <String, QueryColumn>{};
    for (final column in batch.columns) {
      if (columnsById.containsKey(column.id)) {
        issues.add(
          AdvancedVisualIssue(
            AdvancedVisualIssueCode.malformedBatch,
            'Duplicate query column id: ' + column.id + '.',
          ),
        );
      } else {
        columnsById[column.id] = column;
      }
    }
    final byRole = <String, VisualBinding>{};
    for (final binding in spec.bindings) {
      if (byRole.containsKey(binding.role)) {
        issues.add(
          AdvancedVisualIssue(
            AdvancedVisualIssueCode.duplicateBinding,
            'Duplicate role: ' + binding.role + '.',
          ),
        );
      } else {
        byRole[binding.role] = binding;
      }
      if (!columnsById.containsKey(binding.columnId)) {
        issues.add(
          AdvancedVisualIssue(
            AdvancedVisualIssueCode.missingBinding,
            'Binding ' + binding.role + ' is not projected.',
          ),
        );
      }
    }

    for (final role in definition.roles) {
      final binding = byRole[role.name];
      if (binding == null) {
        if (role.required) {
          issues.add(
            AdvancedVisualIssue(
              AdvancedVisualIssueCode.missingBinding,
              'Required role ' + role.name + ' is missing.',
            ),
          );
        }
        continue;
      }
      final column = columnsById[binding.columnId];
      if (column != null && !role.logicalTypes.contains(column.logicalType)) {
        issues.add(
          AdvancedVisualIssue(
            AdvancedVisualIssueCode.invalidBindingType,
            'Role ' + role.name + ' rejects ' + column.logicalType + '.',
          ),
        );
      }
    }

    final allowedRoles = definition.roles.map((role) => role.name).toSet();
    for (final role in byRole.keys) {
      if (!allowedRoles.contains(role) &&
          !(spec.type == 'decomposition_tree' &&
              RegExp(r'^dimension_[1-8]$').hasMatch(role))) {
        issues.add(
          AdvancedVisualIssue(
            AdvancedVisualIssueCode.missingBinding,
            'Undeclared role ' + role + ' is not allowed.',
          ),
        );
      }
    }
    if (spec.type == 'decomposition_tree') {
      final dimensions =
          byRole.keys.where((role) => role.startsWith('dimension_')).toList()
            ..sort();
      if (dimensions.isEmpty) {
        issues.add(
          const AdvancedVisualIssue(
            AdvancedVisualIssueCode.missingBinding,
            'At least one decomposition dimension is required.',
          ),
        );
      } else {
        for (var i = 0; i < dimensions.length; i++) {
          if (dimensions[i] != 'dimension_' + (i + 1).toString()) {
            issues.add(
              const AdvancedVisualIssue(
                AdvancedVisualIssueCode.missingBinding,
                'Decomposition dimensions must be contiguous from dimension_1.',
              ),
            );
            break;
          }
        }
      }
    }
    return AdvancedVisualValidation(issues);
  }
}
