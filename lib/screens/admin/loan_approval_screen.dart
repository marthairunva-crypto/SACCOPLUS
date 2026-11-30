import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../core/theme.dart';
import '../../core/constants.dart';
import '../../core/firebase_service.dart';
import '../../core/audit_service.dart';
import '../../core/sacco_service.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/professional_data_table.dart';
import '../../widgets/sweet_alert.dart';
import '../../utils/csv_export.dart';
import '../../services/loan_math.dart';
import 'loan_details_screen.dart';

class LoanApprovalScreen extends StatefulWidget {
  final bool embedded;
  final Function(String loanId, Map<String, dynamic> loanData)? onLoanTap;
  
  const LoanApprovalScreen({
    super.key, 
    this.embedded = false,
    this.onLoanTap,
  });

  @override
  State<LoanApprovalScreen> createState() => _LoanApprovalScreenState();
}

class _LoanApprovalScreenState extends State<LoanApprovalScreen> {
  final fmt = NumberFormat('#,##0', 'en_US');

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 600;
    
    return Scaffold(
      backgroundColor: AppTheme.surface,
      appBar: (widget.embedded && isMobile) ? null : AppBar(
        title: const Text('Loan Center'),
        automaticallyImplyLeading: !widget.embedded,
        leading: widget.embedded
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back_ios_rounded),
                onPressed: () => Navigator.pop(context),
              ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Recalculate all loans',
            onPressed: _recalculateAllLoans,
          ),
          IconButton(
            icon: const Icon(Icons.file_download_outlined),
            tooltip: 'Export Loans',
            onPressed: _exportLoans,
          ),
        ],
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseService.getAllLoans(),
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (!snap.hasData || snap.data!.docs.isEmpty) {
            return const EmptyState(
              message: 'No loan applications here.',
              icon: Icons.inbox_rounded,
            );
          }

          final loans = snap.data!.docs.map((doc) {
            final data = doc.data() as Map<String, dynamic>;
            return {
              'id': doc.id,
              ...data,
            };
          }).toList();

          // Calculate loan statistics
          int totalLoans = loans.length;
          int clearedLoans = 0;
          int ongoingLoans = 0;
          int overdueLoans = 0;
          double totalLoanAmount = 0;
          double totalOutstanding = 0;

          for (var loan in loans) {
            final amount = (loan['amount'] ?? loan['loanAmount'] ?? 0) as num;
            
            // Use same priority as Member 360, Statement, Loan Details:
            // 1. totalOutstanding (manual corrections)
            // 2. remainingBalance (auto-calculated)
            // 3. principalOutstanding (legacy)
            double outstanding = ((loan['totalOutstanding'] ?? 0) as num).toDouble();
            if (outstanding == 0) outstanding = ((loan['remainingBalance'] ?? 0) as num).toDouble();
            if (outstanding == 0) outstanding = ((loan['principalOutstanding'] ?? 0) as num).toDouble();
            
            final disbursementDate = loan['disbursementDate'] ?? loan['disbursedAt'];
            final duration = loan['duration'] ?? 12;

            totalLoanAmount += amount.toDouble();
            totalOutstanding += outstanding;

            if (outstanding <= 0) {
              clearedLoans++;
            } else if (disbursementDate is Timestamp) {
              final disbursed = disbursementDate.toDate();
              final dueDate = DateTime(
                disbursed.year,
                disbursed.month + (duration as int),
                disbursed.day,
              );
              final now = DateTime.now();
              
              if (now.isAfter(dueDate)) {
                overdueLoans++;
              } else {
                ongoingLoans++;
              }
            } else {
              ongoingLoans++;
            }
          }

          // Recovered = Total Disbursed - Outstanding
          final totalRecovered = totalLoanAmount - totalOutstanding;

          return SingleChildScrollView(
            child: Column(
              children: [
                // Stats Cards Row
                Container(
                  margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final isSmallScreen = constraints.maxWidth < 600;
                    
                    if (isSmallScreen) {
                      return Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          SizedBox(
                            width: (constraints.maxWidth - 8) / 2,
                            child: _buildStatCard('Total Loans', 'UGX ${fmt.format(totalLoanAmount.round())}', Icons.account_balance_wallet, const Color(0xFF1565C0)),
                          ),
                          SizedBox(
                            width: (constraints.maxWidth - 8) / 2,
                            child: _buildStatCard('Outstanding', 'UGX ${fmt.format(totalOutstanding.round())}', Icons.pending_actions, const Color(0xFFD32F2F)),
                          ),
                          SizedBox(
                            width: (constraints.maxWidth - 8) / 2,
                            child: _buildStatCard('Recovered', 'UGX ${fmt.format(totalRecovered.round())}', Icons.check_circle, const Color(0xFF2E7D32)),
                          ),
                        ],
                      );
                    }
                    
                    return Row(
                      children: [
                        Expanded(child: _buildStatCard('Total Loans', 'UGX ${fmt.format(totalLoanAmount.round())}', Icons.account_balance_wallet, const Color(0xFF1565C0))),
                        const SizedBox(width: 8),
                        Expanded(child: _buildStatCard('Outstanding', 'UGX ${fmt.format(totalOutstanding.round())}', Icons.pending_actions, const Color(0xFFD32F2F))),
                        const SizedBox(width: 8),
                        Expanded(child: _buildStatCard('Recovered', 'UGX ${fmt.format(totalRecovered.round())}', Icons.check_circle, const Color(0xFF2E7D32))),
                      ],
                    );
                  },
                ),
              ),
              // Chart Section
              Container(
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade200, width: 1),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.04),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // Use column layout for small screens
                    final isSmallScreen = constraints.maxWidth < 600;
                    
                    if (isSmallScreen) {
                      return Column(
                        children: [
                          // Chart
                          SizedBox(
                            width: 130,
                            height: 130,
                            child: PieChart(
                              PieChartData(
                                sectionsSpace: 2,
                                centerSpaceRadius: 38,
                                sections: [
                                  PieChartSectionData(
                                    color: const Color(0xFF2E7D32),
                                    value: clearedLoans.toDouble(),
                                    title: '$clearedLoans',
                                    radius: 28,
                                    titleStyle: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                  PieChartSectionData(
                                    color: const Color(0xFF1565C0),
                                    value: ongoingLoans.toDouble(),
                                    title: '$ongoingLoans',
                                    radius: 28,
                                    titleStyle: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                  PieChartSectionData(
                                    color: const Color(0xFFD32F2F),
                                    value: overdueLoans.toDouble(),
                                    title: '$overdueLoans',
                                    radius: 28,
                                    titleStyle: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          // Legend
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Portfolio Overview',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 10),
                              _buildLegendItem('Total Loans', totalLoans, Colors.grey.shade700),
                              const SizedBox(height: 6),
                              _buildLegendItem('Cleared', clearedLoans, const Color(0xFF2E7D32)),
                              const SizedBox(height: 6),
                              _buildLegendItem('Ongoing', ongoingLoans, const Color(0xFF1565C0)),
                              const SizedBox(height: 6),
                              _buildLegendItem('Overdue', overdueLoans, const Color(0xFFD32F2F)),
                            ],
                          ),
                        ],
                      );
                    }
                    
                    // Row layout for larger screens
                    return Row(
                      children: [
                        // Doughnut Chart
                        SizedBox(
                          width: 140,
                          height: 140,
                          child: PieChart(
                            PieChartData(
                              sectionsSpace: 2,
                              centerSpaceRadius: 42,
                              sections: [
                                PieChartSectionData(
                                  color: const Color(0xFF2E7D32),
                                  value: clearedLoans.toDouble(),
                                  title: '$clearedLoans',
                                  radius: 32,
                                  titleStyle: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                PieChartSectionData(
                                  color: const Color(0xFF1565C0),
                                  value: ongoingLoans.toDouble(),
                                  title: '$ongoingLoans',
                                  radius: 32,
                                  titleStyle: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                PieChartSectionData(
                                  color: const Color(0xFFD32F2F),
                                  value: overdueLoans.toDouble(),
                                  title: '$overdueLoans',
                                  radius: 32,
                                  titleStyle: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 24),
                        // Legend
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Portfolio Overview',
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 12),
                              _buildLegendItem('Total Loans', totalLoans, Colors.grey.shade700),
                              const SizedBox(height: 8),
                              _buildLegendItem('Cleared', clearedLoans, const Color(0xFF2E7D32)),
                              const SizedBox(height: 8),
                              _buildLegendItem('Ongoing', ongoingLoans, const Color(0xFF1565C0)),
                              const SizedBox(height: 8),
                              _buildLegendItem('Overdue', overdueLoans, const Color(0xFFD32F2F)),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              // Table Section
              LayoutBuilder(
                builder: (context, constraints) {
                  final availableWidth = constraints.maxWidth - 24;
                    
                    return Container(
                      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      constraints: BoxConstraints(maxWidth: availableWidth),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.05),
                            blurRadius: 10,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.hardEdge,
                      child: ProfessionalDataTable(
                tableKey: 'loan_approval',
              columns: [
                const DataTableColumn(
                  key: 'memberName',
                  label: 'Member Name',
                  flex: 3,
                ),
                DataTableColumn(
                  key: 'amount',
                  label: 'Amount',
                  flex: 2,
                  builder: (row) => Text(
                    fmt.format(row['amount'] ?? 0),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                DataTableColumn(
                  key: 'outstanding',
                  label: 'Outstanding',
                  flex: 2,
                  builder: (row) {
                    // Use same priority as all other screens
                    double outstanding = ((row['totalOutstanding'] ?? 0) as num).toDouble();
                    if (outstanding == 0) outstanding = ((row['remainingBalance'] ?? 0) as num).toDouble();
                    if (outstanding == 0) outstanding = ((row['principalOutstanding'] ?? 0) as num).toDouble();
                    
                    return Text(
                      fmt.format(outstanding.round()),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFD32F2F),
                      ),
                    );
                  },
                ),
                DataTableColumn(
                  key: 'createdAt',
                  label: 'Created',
                  flex: 2,
                  builder: (row) {
                    // Show disbursement date if available, otherwise creation date
                    final disbursementDate = row['disbursementDate'] ?? row['disbursedAt'];
                    final createdAt = row['createdAt'];
                    
                    final dateToShow = disbursementDate ?? createdAt;
                    
                    if (dateToShow is Timestamp) {
                      return Text(
                        DateFormat('dd MMM yy').format(dateToShow.toDate()),
                        style: const TextStyle(fontSize: 12),
                      );
                    }
                    return const Text('-', style: TextStyle(fontSize: 12));
                  },
                ),
                DataTableColumn(
                  key: 'disbursementDate',
                  label: 'Disbursed',
                  flex: 2,
                  builder: (row) {
                    // Try multiple possible field names
                    final disbursementDate = row['disbursementDate'] ?? row['disbursedAt'] ?? row['Disbursement Date'];
                    
                    if (disbursementDate is Timestamp) {
                      return Text(
                        DateFormat('dd MMM yy').format(disbursementDate.toDate()),
                        style: const TextStyle(fontSize: 12),
                      );
                    } else if (disbursementDate is String && disbursementDate.isNotEmpty) {
                      try {
                        final date = DateFormat('MMMM d, yyyy').parse(disbursementDate);
                        return Text(
                          DateFormat('dd MMM yy').format(date),
                          style: const TextStyle(fontSize: 12),
                        );
                      } catch (e) {
                        return Text(disbursementDate, style: const TextStyle(fontSize: 11));
                      }
                    }
                    return const Text('-', style: TextStyle(fontSize: 12, color: Colors.grey));
                  },
                ),
                DataTableColumn(
                  key: 'dueDate',
                  label: 'Due Date',
                  flex: 2,
                  builder: (row) {
                    // Calculate due date from disbursement + duration
                    final disbursementDate = row['disbursementDate'] ?? row['disbursedAt'];
                    final duration = row['duration'] ?? 12;
                    
                    if (disbursementDate is Timestamp) {
                      final disbursed = disbursementDate.toDate();
                      final dueDate = DateTime(
                        disbursed.year,
                        disbursed.month + (duration as int),
                        disbursed.day,
                      );
                      
                      // Calculate days overdue
                      final now = DateTime.now();
                      final isOverdue = now.isAfter(dueDate);
                      final daysOverdue = isOverdue ? now.difference(dueDate).inDays : 0;
                      
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            DateFormat('dd MMM yy').format(dueDate),
                            style: TextStyle(
                              fontSize: 12,
                              color: isOverdue ? const Color(0xFFD32F2F) : Colors.black87,
                              fontWeight: isOverdue ? FontWeight.w600 : FontWeight.normal,
                            ),
                          ),
                          if (isOverdue && daysOverdue > 0) ...[
                            const SizedBox(height: 2),
                            Text(
                              '+$daysOverdue d',
                              style: const TextStyle(
                                fontSize: 10,
                                color: Color(0xFFD32F2F),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      );
                    }
                    return const Text('-', style: TextStyle(fontSize: 12));
                  },
                ),
                DataTableColumn(
                  key: 'status',
                  label: 'Status',
                  flex: 2,
                  builder: (row) {
                    // Calculate smart status based on payment and due date
                    // Use same priority as all other screens
                    double outstanding = ((row['totalOutstanding'] ?? 0) as num).toDouble();
                    if (outstanding == 0) outstanding = ((row['remainingBalance'] ?? 0) as num).toDouble();
                    if (outstanding == 0) outstanding = ((row['principalOutstanding'] ?? 0) as num).toDouble();
                    
                    final disbursementDate = row['disbursementDate'] ?? row['disbursedAt'];
                    final duration = row['duration'] ?? 12;
                    
                    Color bgColor;
                    Color textColor;
                    String label;
                    
                    // Check if cleared/paid
                    if (outstanding <= 0) {
                      bgColor = const Color(0xFFE8F5E9);
                      textColor = const Color(0xFF2E7D32);
                      label = 'Cleared';
                    } else if (disbursementDate is Timestamp) {
                      // Calculate if overdue
                      final disbursed = disbursementDate.toDate();
                      final dueDate = DateTime(
                        disbursed.year,
                        disbursed.month + (duration as int),
                        disbursed.day,
                      );
                      final now = DateTime.now();
                      final isOverdue = now.isAfter(dueDate);
                      
                      if (isOverdue) {
                        bgColor = const Color(0xFFFFEBEE);
                        textColor = const Color(0xFFD32F2F);
                        label = 'Overdue';
                      } else {
                        bgColor = const Color(0xFFE3F2FD);
                        textColor = const Color(0xFF1565C0);
                        label = 'Ongoing';
                      }
                    } else {
                      // Fallback to stored status
                      final status = row['status'] ?? '';
                      if (status == AppConstants.statusPending) {
                        bgColor = const Color(0xFFFFF3E0);
                        textColor = const Color(0xFFE65100);
                        label = 'Pending';
                      } else {
                        bgColor = const Color(0xFFE3F2FD);
                        textColor = const Color(0xFF1565C0);
                        label = 'Ongoing';
                      }
                    }
                    
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: bgColor,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: textColor,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    );
                  },
                ),
                DataTableColumn(
                  key: 'actions',
                  label: 'Actions',
                  flex: 3,
                  builder: (row) {
                    final loanId = row['id'];
                    
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () => _showLoanDetails(context, loanId, row),
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: const Color(0xFFE3F2FD),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(Icons.visibility_outlined, size: 16, color: Color(0xFF1565C0)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () => _editLoan(loanId, row),
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF3E0),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(Icons.edit_outlined, size: 16, color: Color(0xFFE65100)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () => _deleteLoan(loanId, row),
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFEBEE),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(Icons.delete_outline, size: 16, color: Color(0xFFD32F2F)),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
              data: loans,
              onRowTap: (row) => _showLoanDetails(context, row['id'], row),
              filters: [
                TableFilter(
                  key: 'status',
                  label: 'Status',
                  options: const [
                    FilterOption(value: 'pending', label: 'Pending'),
                    FilterOption(value: 'approved', label: 'Approved'),
                    FilterOption(value: 'rejected', label: 'Rejected'),
                    FilterOption(value: 'cleared', label: 'Cleared/Paid'),
                  ],
                ),
                TableFilter(
                  key: 'loanType',
                  label: 'Type',
                  options: const [
                    FilterOption(value: 'business', label: 'Business'),
                    FilterOption(value: 'agriculture', label: 'Agriculture'),
                    FilterOption(value: 'emergency', label: 'Emergency'),
                    FilterOption(value: 'education', label: 'Education'),
                    FilterOption(value: 'development', label: 'Development'),
                  ],
                ),
              ],
              searchPlaceholder: 'Search by member name, purpose...',
                  ),
                      );
                    },
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  int _calculateDaysOverdue(Map<String, dynamic> loan) {
    final dueDate = loan['dueDate'];
    if (dueDate == null) return 0;

    DateTime? due;
    if (dueDate is Timestamp) {
      due = dueDate.toDate();
    } else if (dueDate is DateTime) {
      due = dueDate;
    }

    if (due == null) return 0;

    final now = DateTime.now();
    if (now.isAfter(due)) {
      return now.difference(due).inDays;
    }
    return 0;
  }

  void _handleAction(String loanId, String action, String farmerName) {
    if (action == AppConstants.statusApproved) {
      _doUpdate(loanId, AppConstants.statusApproved);
    } else {
      _showRejectDialog(loanId);
    }
  }

  Future<void> _markLoanAsPaid(String loanId, String farmerName, Map<String, dynamic> loanData) async {
    // Show confirmation dialog
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Mark Loan as Paid', style: GoogleFonts.poppins(fontWeight: FontWeight.w600)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Are you sure you want to mark this loan as fully paid?', 
                style: GoogleFonts.poppins(fontSize: 14)),
            const SizedBox(height: 16),
            Text('Member: $farmerName', style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600)),
            Text('Amount: UGX ${NumberFormat('#,###').format(loanData['amount'] ?? 0)}', 
                style: GoogleFonts.poppins(fontSize: 13)),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.shade200),
              ),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: Colors.orange.shade700, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'This will set the remaining balance to 0 and mark the loan as cleared.',
                      style: GoogleFonts.poppins(fontSize: 11, color: Colors.orange.shade900),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
            child: const Text('Mark as Paid'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      // Update loan in Firestore
      await FirebaseFirestore.instance
          .collection('loans')
          .doc(loanId)
          .update({
        'balance': 0,
        'status': 'cleared',
        'clearedAt': FieldValue.serverTimestamp(),
        'clearedBy': FirebaseService.sessionUid,
        'manuallyCleared': true,
        'clearNote': 'Manually marked as paid by admin',
      });

      if (!mounted) return;
      
      SweetAlert.show(
        context: context,
        title: 'Success',
        message: 'Loan marked as fully paid for $farmerName',
        type: SweetAlertType.success,
      );
    } catch (e) {
      if (!mounted) return;
      
      SweetAlert.show(
        context: context,
        title: 'Error',
        message: e.toString(),
        type: SweetAlertType.error,
      );
    }
  }

  Future<void> _recalculateAllLoans() async {
    try {
      // Show confirmation dialog
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Recalculate All Loans?'),
          content: const Text(
            'This will recalculate outstanding balances and arrears for all active loans using the correct calculation method. This may take a few moments.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Recalculate'),
            ),
          ],
        ),
      );

      if (confirmed != true) return;

      if (!mounted) return;
      
      // Show progress indicator
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => Center(
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text('Recalculating all loans...', style: GoogleFonts.inter()),
              ],
            ),
          ),
        ),
      );

      // Get all active loans
      final loansSnap = await FirebaseFirestore.instance
          .collection(AppConstants.loansCol)
          .get();

      int updated = 0;
      for (final doc in loansSnap.docs) {
        final loan = {'id': doc.id, ...doc.data()};
        if (!LoanMath.isActive(loan)) continue;

        try {
          await LoanMath.recalculate(doc.id);
          updated++;
        } catch (e) {
          debugPrint('Failed to recalculate loan ${doc.id}: $e');
        }
      }

      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop(); // Close progress dialog
      
      SweetAlert.show(
        context: context,
        title: 'Success',
        message: 'Successfully recalculated $updated loans!',
        type: SweetAlertType.success,
      );
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop(); // Close progress dialog
      
      SweetAlert.show(
        context: context,
        title: 'Error',
        message: 'Recalculation failed: ${e.toString()}',
        type: SweetAlertType.error,
      );
    }
  }

  Future<void> _exportLoans() async {
    // Show export options dialog
    final exportType = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Export Loans', style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.table_chart, color: Color(0xFF2E7D32)),
              title: const Text('Export as CSV'),
              subtitle: const Text('Excel-compatible spreadsheet'),
              onTap: () => Navigator.pop(ctx, 'csv'),
            ),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf, color: Color(0xFFD32F2F)),
              title: const Text('Export as PDF'),
              subtitle: const Text('Professional formatted document'),
              onTap: () => Navigator.pop(ctx, 'pdf'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );

    if (exportType == null) return;

    try {
      if (!mounted) return;

      final loans = await FirebaseService.getAllLoansOnce();

      if (loans.isEmpty) {
        if (!mounted) return;
        
        SweetAlert.show(
          context: context,
          title: 'No Data',
          message: 'No loans to export',
          type: SweetAlertType.warning,
        );
        return;
      }

      if (exportType == 'csv') {
        CsvExport.exportLoans(loans);
        if (!mounted) return;
        
        SweetAlert.show(
          context: context,
          title: 'Success',
          message: 'Exported ${loans.length} loans to CSV',
          type: SweetAlertType.success,
        );
      } else {
        await _exportLoansPDF(loans);
      }
    } catch (e) {
      if (!mounted) return;
      
      SweetAlert.show(
        context: context,
        title: 'Error',
        message: 'Export failed: ${e.toString()}',
        type: SweetAlertType.error,
      );
    }
  }

  Future<void> _exportLoansPDF(List<Map<String, dynamic>> loans) async {
    try {
      debugPrint('=== Starting PDF Export ===');
      debugPrint('Total loans: ${loans.length}');
      
      final pdf = pw.Document();
      final fmt = NumberFormat('#,##0', 'en_US');
      final dateFormat = DateFormat('dd MMM yyyy');
      final now = DateTime.now();

      // Get SACCO name from service with fallback
      final saccoName = SaccoService.current.saccoName.isNotEmpty 
          ? SaccoService.current.saccoName 
          : 'SACCO';
      
      debugPrint('SACCO Name: $saccoName');

      // Calculate totals
      double totalDisbursed = 0;
      double totalOutstanding = 0;
      double totalRecovered = 0;
      int clearedCount = 0;
      int ongoingCount = 0;
      int overdueCount = 0;

      debugPrint('Calculating totals...');
      for (var loan in loans) {
        try {
          final amount = ((loan['amount'] ?? loan['loanAmount'] ?? 0) as num).toDouble();
          
          // Use same priority as all other screens
          double outstanding = ((loan['totalOutstanding'] ?? 0) as num).toDouble();
          if (outstanding == 0) outstanding = ((loan['remainingBalance'] ?? 0) as num).toDouble();
          if (outstanding == 0) outstanding = ((loan['principalOutstanding'] ?? 0) as num).toDouble();

          totalDisbursed += amount;
          totalOutstanding += outstanding;

          if (outstanding <= 0) {
            clearedCount++;
          } else {
            final disbursementDate = loan['disbursementDate'] ?? loan['disbursedAt'];
            final duration = loan['duration'] ?? 12;
            
            if (disbursementDate != null && disbursementDate is Timestamp) {
              final disbursed = disbursementDate.toDate();
              final dueDate = DateTime(
                disbursed.year,
                disbursed.month + (duration as int),
                disbursed.day,
              );
              if (DateTime.now().isAfter(dueDate)) {
                overdueCount++;
              } else {
                ongoingCount++;
              }
            } else {
              ongoingCount++;
            }
          }
        } catch (e) {
          debugPrint('Error calculating loan totals: $e');
        }
      }

      totalRecovered = totalDisbursed - totalOutstanding;
      
      debugPrint('Totals calculated successfully');
      debugPrint('Creating PDF pages...');

      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(40),
          build: (context) {
            debugPrint('Building PDF page content...');
            try {
              return [
                // Header
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          saccoName.toUpperCase(),
                          style: pw.TextStyle(
                            fontSize: 20,
                            fontWeight: pw.FontWeight.bold,
                            letterSpacing: 1.2,
                          ),
                        ),
                        pw.SizedBox(height: 4),
                        pw.Text(
                          'LOAN PORTFOLIO REPORT',
                          style: const pw.TextStyle(
                            fontSize: 10,
                            color: PdfColors.grey700,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                    pw.Text(
                      'Generated: ${dateFormat.format(now)}',
                      style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
                    ),
                  ],
                ),
                pw.SizedBox(height: 8),
                pw.Divider(color: PdfColors.grey800, thickness: 2),
                pw.SizedBox(height: 20),

                // Portfolio Summary - Bank Statement Style (No Box)
                pw.Text(
                  'PORTFOLIO SUMMARY',
                  style: pw.TextStyle(
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                    letterSpacing: 0.5,
                  ),
                ),
                pw.SizedBox(height: 12),
                
                // Summary in clean grid format
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          _buildPDFSummaryRow('Total Loans', '${loans.length}'),
                          pw.SizedBox(height: 10),
                          _buildPDFSummaryRow('Cleared', '$clearedCount'),
                          pw.SizedBox(height: 10),
                          _buildPDFSummaryRow('Ongoing', '$ongoingCount'),
                          pw.SizedBox(height: 10),
                          _buildPDFSummaryRow('Overdue', '$overdueCount'),
                        ],
                      ),
                    ),
                    pw.SizedBox(width: 40),
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          _buildPDFSummaryRow('Total Disbursed', 'UGX ${fmt.format(totalDisbursed.round())}'),
                          pw.SizedBox(height: 10),
                          _buildPDFSummaryRow('Outstanding', 'UGX ${fmt.format(totalOutstanding.round())}'),
                          pw.SizedBox(height: 10),
                          _buildPDFSummaryRow('Recovered', 'UGX ${fmt.format(totalRecovered.round())}'),
                          pw.SizedBox(height: 10),
                          _buildPDFSummaryRow(
                            'Recovery Rate',
                            totalDisbursed > 0 
                              ? '${((totalRecovered / totalDisbursed) * 100).toStringAsFixed(1)}%'
                              : '0%',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                pw.SizedBox(height: 25),

            // Loans Table
            pw.Text(
              'LOAN DETAILS',
              style: pw.TextStyle(
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
                letterSpacing: 0.5,
              ),
            ),
            pw.SizedBox(height: 10),

            pw.Table(
              border: pw.TableBorder.symmetric(
                outside: pw.BorderSide(color: PdfColors.grey800, width: 1),
                inside: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
              ),
              columnWidths: {
                0: const pw.FlexColumnWidth(2.5),  // Member
                1: const pw.FlexColumnWidth(1.5),  // Amount
                2: const pw.FlexColumnWidth(1.5),  // Outstanding
                3: const pw.FlexColumnWidth(1.5),  // Disbursed
                4: const pw.FlexColumnWidth(1.5),  // Due Date
                5: const pw.FlexColumnWidth(1.8), // Status
              },
              children: [
                // Header row with dark background
                pw.TableRow(
                  decoration: const pw.BoxDecoration(color: PdfColors.grey800),
                  children: [
                    _buildPDFTableHeader('Member Name'),
                    _buildPDFTableHeader('Amount'),
                    _buildPDFTableHeader('Outstanding'),
                    _buildPDFTableHeader('Disbursed'),
                    _buildPDFTableHeader('Due Date'),
                    _buildPDFTableHeader('Status'),
                  ],
                ),
                // Data rows with alternating colors
                ...loans.asMap().entries.map((entry) {
                  final index = entry.key;
                  final loan = entry.value;
                  final isEvenRow = index % 2 == 0;
                  
                  try {
                    final memberName = loan['memberName']?.toString() ?? 'N/A';
                    final amount = ((loan['amount'] ?? loan['loanAmount'] ?? 0) as num).toDouble();
                    
                    // Use same priority as all other screens
                    double outstanding = ((loan['totalOutstanding'] ?? 0) as num).toDouble();
                    if (outstanding == 0) outstanding = ((loan['remainingBalance'] ?? 0) as num).toDouble();
                    if (outstanding == 0) outstanding = ((loan['principalOutstanding'] ?? 0) as num).toDouble();

                    final disbursementDate = loan['disbursementDate'] ?? loan['disbursedAt'];
                    final duration = (loan['duration'] ?? 12) as int;

                    String disbursedStr = '-';
                    String dueDateStr = '-';
                    String status = 'Ongoing';

                    if (outstanding <= 0) {
                      status = 'Cleared';
                    } else if (disbursementDate != null && disbursementDate is Timestamp) {
                      final disbursed = disbursementDate.toDate();
                      disbursedStr = dateFormat.format(disbursed);
                      
                      final dueDate = DateTime(
                        disbursed.year,
                        disbursed.month + duration,
                        disbursed.day,
                      );
                      dueDateStr = dateFormat.format(dueDate);
                      
                      if (DateTime.now().isAfter(dueDate)) {
                        final daysOverdue = DateTime.now().difference(dueDate).inDays;
                        status = 'Overdue (+$daysOverdue d)';
                      }
                    }

                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: isEvenRow ? PdfColors.grey100 : PdfColors.white,
                      ),
                      children: [
                        _buildPDFTableCell(memberName),
                        _buildPDFTableCell(fmt.format(amount.round())),
                        _buildPDFTableCell(fmt.format(outstanding.round())),
                        _buildPDFTableCell(disbursedStr),
                        _buildPDFTableCell(dueDateStr),
                        _buildPDFTableCell(status),
                      ],
                    );
                  } catch (e) {
                    // Skip problematic loans
                    debugPrint('Error processing loan for PDF: $e');
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: isEvenRow ? PdfColors.grey100 : PdfColors.white,
                      ),
                      children: [
                        _buildPDFTableCell('Error'),
                        _buildPDFTableCell('-'),
                        _buildPDFTableCell('-'),
                        _buildPDFTableCell('-'),
                        _buildPDFTableCell('-'),
                        _buildPDFTableCell('-'),
                      ],
                    );
                  }
                }).toList(),
              ],
            ),

            pw.SizedBox(height: 30),

            // Bank-style Footer
            pw.Divider(color: PdfColors.grey400, thickness: 0.5),
            pw.SizedBox(height: 8),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'This is a system-generated report from $saccoName',
                  style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
                ),
                pw.Text(
                  DateFormat('dd MMM yyyy HH:mm').format(now),
                  style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
                ),
              ],
            ),
          ];
        } catch (e, stackTrace) {
          debugPrint('Error building PDF page: $e');
          debugPrint('Stack trace: $stackTrace');
          rethrow;
        }
      },
        ),
      );

      debugPrint('PDF pages created successfully');
      debugPrint('Showing PDF preview...');

      // Show PDF preview and print/save dialog
      await Printing.layoutPdf(
        onLayout: (format) async => pdf.save(),
        name: 'loan_portfolio_${DateFormat('yyyyMMdd_HHmmss').format(now)}.pdf',
      );

      debugPrint('PDF export completed');

      if (!mounted) return;
      
      SweetAlert.show(
        context: context,
        title: 'Success',
        message: 'Generated PDF for ${loans.length} loans',
        type: SweetAlertType.success,
      );
    } catch (e, stackTrace) {
      debugPrint('=== PDF Export Error ===');
      debugPrint('Error: $e');
      debugPrint('Stack trace: $stackTrace');
      
      if (!mounted) return;
      
      SweetAlert.show(
        context: context,
        title: 'Error',
        message: 'PDF generation failed: $e',
        type: SweetAlertType.error,
      );
    }
  }

  pw.Widget _buildPDFSummaryRow(String label, String value) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          label,
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          value,
          style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
        ),
      ],
    );
  }

  pw.Widget _buildPDFTableHeader(String text) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: 8,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.white,
        ),
        textAlign: pw.TextAlign.left,
      ),
    );
  }

  pw.Widget _buildPDFTableCell(String text) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: pw.Text(
        text,
        style: const pw.TextStyle(fontSize: 8),
        textAlign: pw.TextAlign.left,
      ),
    );
  }

  void _doUpdate(String loanId, String status, {String? note}) async {
    await FirebaseService.updateLoanStatus(loanId, status, note: note);
    AuditService.log(
      action: status == AppConstants.statusApproved
          ? AuditService.kLoanApproved
          : AuditService.kLoanRejected,
      description: 'Loan ${status.toLowerCase()} by admin',
      targetId: loanId,
      meta: note != null ? {'note': note} : null,
    );
    if (!mounted) return;
    
    SweetAlert.show(
      context: context,
      title: 'Success',
      message: 'Loan ${status.toLowerCase()} successfully',
      type: status == AppConstants.statusApproved 
          ? SweetAlertType.success 
          : SweetAlertType.warning,
    );
  }

  void _showRejectDialog(String loanId) {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Reject Loan',
            style: GoogleFonts.poppins(fontWeight: FontWeight.w600)),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Reason for rejection',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _doUpdate(loanId, AppConstants.statusRejected,
                  note: ctrl.text.trim());
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.error),
            child: const Text('Reject'),
          ),
        ],
      ),
    );
  }

  Future<void> _editLoan(String loanId, Map<String, dynamic> loanData) async {
    // Show loan card dialog for editing
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => LoanDetailsScreen(loanId: loanId, initialLoanData: loanData),
      ),
    );
    
    // Refresh the list after dialog closes
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _deleteLoan(String loanId, Map<String, dynamic> loanData) async {
    final memberName = loanData['memberName'] ?? 'this member';
    final amount = loanData['amount'] ?? 0;
    
    // Show confirmation dialog
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete Loan', style: GoogleFonts.poppins(fontWeight: FontWeight.w600)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Are you sure you want to delete this loan?', 
                style: GoogleFonts.poppins(fontSize: 14)),
            const SizedBox(height: 16),
            Text('Member: $memberName', style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600)),
            Text('Amount: UGX ${NumberFormat('#,###').format(amount)}', 
                style: GoogleFonts.poppins(fontSize: 13)),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.red.shade200),
              ),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: Colors.red.shade700, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'This action cannot be undone!',
                      style: GoogleFonts.poppins(fontSize: 11, color: Colors.red.shade900, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      // Delete the loan from Firestore
      await FirebaseFirestore.instance
          .collection('saccoplus-loans')
          .doc(loanId)
          .delete();

      if (mounted) {
        SweetAlert.show(
          context: context,
          title: 'Success',
          message: 'Loan deleted for $memberName',
          type: SweetAlertType.success,
        );
      }

      // Log audit trail
      await AuditService.log(
        action: 'delete_loan',
        description: 'Deleted loan for $memberName (UGX ${NumberFormat('#,###').format(amount)})',
      );
    } catch (e) {
      if (mounted) {
        SweetAlert.show(
          context: context,
          title: 'Error',
          message: 'Error deleting loan: $e',
          type: SweetAlertType.error,
        );
      }
    }
  }

  Widget _buildLegendItem(String label, int count, Color color) {
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: Colors.grey.shade700,
            ),
          ),
        ),
        Text(
          count.toString(),
          style: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: Colors.black87,
          ),
        ),
      ],
    );
  }

  Widget _buildStatCard(String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(height: 10),
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showLoanDetails(BuildContext context, String loanId, Map<String, dynamic> loan) async {
    // Debug logging
    print('=== OPENING LOAN CARD ===');
    print('LoanID: $loanId');
    print('Member Name: ${loan['memberName']}');
    print('Amount: ${loan['amount']}');
    
    // Use same priority as all other screens
    double outstanding = ((loan['totalOutstanding'] ?? 0) as num).toDouble();
    if (outstanding == 0) outstanding = ((loan['remainingBalance'] ?? 0) as num).toDouble();
    if (outstanding == 0) outstanding = ((loan['principalOutstanding'] ?? 0) as num).toDouble();
    print('Outstanding: $outstanding');
    print('  - totalOutstanding: ${loan['totalOutstanding']}');
    print('  - remainingBalance: ${loan['remainingBalance']}');
    print('  - principalOutstanding: ${loan['principalOutstanding']}');
    print('========================');
    
    // If embedded in dashboard with callback, use it
    if (widget.onLoanTap != null) {
      widget.onLoanTap!(loanId, loan);
      return;
    }
    
    // Otherwise, navigate to new page
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => LoanDetailsScreen(loanId: loanId, initialLoanData: loan),
      ),
    );
    
    // Refresh the list after dialog closes
    if (mounted) {
      setState(() {});
    }
  }

  String _formatDate(dynamic date) {
    if (date == null) return 'N/A';
    
    try {
      if (date is Timestamp) {
        return DateFormat('MMM d, yyyy').format(date.toDate());
      } else if (date is String) {
        // Try parsing string date
        final parsedDate = DateTime.tryParse(date);
        if (parsedDate != null) {
          return DateFormat('MMM d, yyyy').format(parsedDate);
        }
        // Return as-is if can't parse
        return date;
      } else if (date is DateTime) {
        return DateFormat('MMM d, yyyy').format(date);
      }
    } catch (e) {
      // Ignore parsing errors
    }
    
    return 'N/A';
  }

  Widget _buildDetailRow(String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(
              label,
              style: GoogleFonts.poppins(
                fontSize: 13,
                color: Colors.grey.shade600,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: GoogleFonts.poppins(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: color ?? Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
